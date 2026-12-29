defmodule Gamend.Notifications do
  @moduledoc """
  Notifications context – create, list, and delete persisted user-to-user
  notifications.

  Notifications can only be sent to accepted friends. They are stored in the
  database so that recipients receive them even when offline. On WebSocket
  connect the client gets all undeleted notifications (ordered by timestamp).
  New notifications are also pushed in real-time via PubSub.

  ## PubSub Events

  This module broadcasts to the `"notifications:user:<user_id>"` topic:

  - `{:notification_created, notification}` – a new notification was created
  - `{:notifications_read, %{ids: ids, unread_count: count}}` – the unread
    count moved: notifications marked read (`mark_notifications_read/2`,
    `mark_all_notifications_read/1`, `mark_notification_read/2`), their ids,
    or unread ones deleted (`delete_notifications/2` and the other deletes),
    no ids

  ## Usage

      # Send a notification to a friend
      {:ok, notification} = Notifications.send_notification(sender_id, %{
        "user_id" => recipient_id,
        "title" => "Game invite",
        "content" => "Join my lobby!",
        "metadata" => %{"lobby_id" => "0198c0de-7f2a-7e3b-9c4d-1a2b3c4d5e6f"}
      })

      # List all notifications for a user (ordered oldest-first)
      notifications = Notifications.list_notifications(user_id)

      # Delete notifications by IDs (only owner can delete)
      {deleted_count, nil} = Notifications.delete_notifications(user_id, [1, 2, 3])

      # Count notifications for a user
      count = Notifications.count_notifications(user_id)
  """

  import Ecto.Query, warn: false

  use Nebulex.Caching, cache: Gamend.Cache

  alias Gamend.Accounts.User
  alias Gamend.Friends
  alias Gamend.Notifications.Announcements
  alias Gamend.Notifications.Digest
  alias Gamend.Notifications.Notification
  alias Gamend.Notifications.Preferences
  alias Gamend.Repo
  alias Gamend.Repo.AdvisoryLock

  require Gamend.Notifications.NotificationChannel, as: NotificationChannel
  require Gamend.Sent.SentKind, as: SentKind
  require Gamend.SortKey, as: SortKey

  @type user_id :: Ecto.UUID.t()

  # A recipient's inbox, for the cap on what friends send (`send_capped/4`).
  @inbox_lock "notifications_inbox"

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @doc "Subscribe to notification events for a specific user."
  @spec subscribe(user_id()) :: :ok | {:error, term()}
  def subscribe(user_id) when is_binary(user_id) do
    Phoenix.PubSub.subscribe(Gamend.PubSub, "notifications:user:#{user_id}")
  end

  @doc "Unsubscribe from notification events for a specific user."
  @spec unsubscribe(user_id()) :: :ok
  def unsubscribe(user_id) when is_binary(user_id) do
    Phoenix.PubSub.unsubscribe(Gamend.PubSub, "notifications:user:#{user_id}")
  end

  @unread_row "unread_notifications"

  defp broadcast_user(user_id, event) when is_binary(user_id) do
    Gamend.Broadcast.publish("notifications:user:#{user_id}", event)
    Gamend.KV.refresh(@unread_row, user_id: user_id)
  end

  @doc """
  The row `unread_notifications` (`Gamend.KV.Computed`) for the user in
  `scope`: `%{"count" => n}`, how many of their notifications are not yet
  read, or nil with no user. A client subscribed to it has the count from
  its subscription's answer and each change after, with no read of its own.
  """
  @spec unread_row(%{user_id: String.t() | nil}) :: map() | nil
  def unread_row(%{user_id: id}) when is_binary(id),
    do: %{"count" => count_unread_notifications(id)}

  def unread_row(_scope), do: nil

  # ---------------------------------------------------------------------------
  # Cache helpers
  # ---------------------------------------------------------------------------

  @doc false
  defp notifications_version(user_id) do
    Gamend.Cache.get!({:notifications, :version, user_id}) || 1
  end

  # Global row-version for get_notification/1 (no user_id available at read time),
  # bumped when an existing notification row changes (update/delete/bulk) — not on
  # insert, since a new row can't invalidate a cached existing one.
  defp notification_row_version, do: Gamend.Cache.get!({:notifications, :row_version}) || 1
  defp bump_notification_row, do: Gamend.Cache.bump_version({:notifications, :row_version})

  # At once, not in a task: a writer evicts its own node's copy before it
  # answers, so the counts it reads back are the ones after its write (they
  # read stale after a delete). `bump_version/1` also bumps again after the
  # enclosing transaction commits, and reaches the other nodes itself.
  @doc false
  @spec invalidate_notifications_cache(user_id()) :: :ok
  def invalidate_notifications_cache(user_id) when is_binary(user_id) do
    _ = Gamend.Cache.bump_version({:notifications, :version, user_id})
    _ = bump_notification_row()
    :ok
  end

  # ---------------------------------------------------------------------------
  # Queries
  # ---------------------------------------------------------------------------

  @doc """
  List a user's notifications, a page at a time: oldest first, so the client
  receives them in chronological order, or newest first, as the site's
  notifications page shows them.

  Options: `:page`, `:page_size` and `:sort_by`, `Gamend.SortKey`'s
  `inserted_at_asc` (oldest first, the default) or `inserted_at` (newest
  first).
  """
  @spec list_notifications(user_id(), keyword()) :: [Notification.t()]
  @decorate cacheable(
              key:
                {:notifications, :list, notifications_version(user_id), user_id,
                 Keyword.get(opts, :page, 1), Keyword.get(opts, :page_size, 25),
                 Keyword.get(opts, :sort_by, SortKey.inserted_at_asc())},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def list_notifications(user_id, opts \\ []) when is_binary(user_id) do
    direction =
      case Keyword.get(opts, :sort_by, SortKey.inserted_at_asc()) do
        SortKey.inserted_at_asc() -> :asc
        SortKey.inserted_at() -> :desc
      end

    from(n in Notification,
      where: n.recipient_id == ^user_id,
      order_by: [{^direction, n.inserted_at}, {^direction, n.id}],
      preload: [:sender]
    )
    |> Gamend.Query.page(opts)
    |> Repo.all()
  end

  @doc """
  Returns the `limit` most recent notifications, ordered oldest-first (so they
  can be replayed in chronological order on connect without loading the user's
  entire history).
  """
  @spec list_recent_notifications(Ecto.UUID.t(), pos_integer()) :: [Notification.t()]
  def list_recent_notifications(user_id, limit)
      when is_binary(user_id) and is_integer(limit) and limit > 0 do
    from(n in Notification,
      where: n.recipient_id == ^user_id,
      order_by: [desc: n.inserted_at, desc: n.id],
      limit: ^limit,
      preload: [:sender]
    )
    |> Repo.all()
    |> Enum.reverse()
  end

  @doc "Count total notifications for a user."
  @spec count_notifications(user_id()) :: non_neg_integer()
  @decorate cacheable(
              key: {:notifications, :count, notifications_version(user_id), user_id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def count_notifications(user_id) when is_binary(user_id) do
    Repo.one(
      from(n in Notification,
        where: n.recipient_id == ^user_id,
        select: count(n.id)
      )
    ) || 0
  end

  @doc "Count unread notifications for a user."
  @spec count_unread_notifications(user_id()) :: non_neg_integer()
  @decorate cacheable(
              key: {:notifications, :count_unread, notifications_version(user_id), user_id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def count_unread_notifications(user_id) when is_binary(user_id) do
    Repo.one(
      from(n in Notification,
        where: n.recipient_id == ^user_id and n.read == false,
        select: count(n.id)
      )
    ) || 0
  end

  @doc """
  List notifications for a user filtered by title (e.g. `\"party_invite\"`, `\"group_invite\"`).

  Results are ordered newest-first and cached with the same version-based TTL
  as `list_notifications/2`.
  """
  @spec list_notifications_by_title(user_id(), String.t()) :: [Notification.t()]
  @decorate cacheable(
              key: {:notifications, :by_title, notifications_version(user_id), user_id, title},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def list_notifications_by_title(user_id, title)
      when is_binary(user_id) and is_binary(title) do
    from(n in Notification,
      where: n.recipient_id == ^user_id and n.title == ^title,
      order_by: [desc: n.inserted_at]
    )
    |> Repo.all()
  end

  @doc """
  List notifications sent by a user filtered by title.

  Useful for a leader to see which invites they have sent that are still pending.
  Results are ordered newest-first and cached with the same version-based TTL.
  """
  @spec list_sent_notifications_by_title(user_id(), String.t()) :: [Notification.t()]
  @decorate cacheable(
              key:
                {:notifications, :sent_by_title, notifications_version(user_id), user_id, title},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def list_sent_notifications_by_title(user_id, title)
      when is_binary(user_id) and is_binary(title) do
    from(n in Notification,
      where: n.sender_id == ^user_id and n.title == ^title,
      order_by: [desc: n.inserted_at]
    )
    |> Repo.all()
  end

  @doc """
  Mark a single notification as read. Only the recipient can mark it; one
  already read answers it as it is.
  """
  @spec mark_notification_read(user_id(), Ecto.UUID.t()) ::
          {:ok, Notification.t()} | {:error, atom()}
  def mark_notification_read(user_id, notification_id)
      when is_binary(user_id) and is_binary(notification_id) do
    case Repo.one(
           from(n in Notification,
             where: n.id == ^notification_id and n.recipient_id == ^user_id
           )
         ) do
      nil ->
        {:error, :not_found}

      %Notification{read: true} = notification ->
        {:ok, notification}

      notification ->
        notification
        |> Ecto.Changeset.change(read: true)
        |> Repo.update()
        |> case do
          {:ok, updated} ->
            read_moved(user_id, [updated.id])
            {:ok, updated}

          error ->
            error
        end
    end
  end

  @doc """
  Mark all notifications as read for a user: `{marked, unread_count}`.
  Those it marks are told to the user's other connections
  (`notifications_read`).
  """
  @spec mark_all_notifications_read(user_id()) :: {non_neg_integer(), non_neg_integer()}
  def mark_all_notifications_read(user_id) when is_binary(user_id) do
    # The notifications page calls this on every visit: with nothing unread
    # the cached lists and counts are still right, and dropping them made the
    # page read them all again.
    mark_read(user_id, from(n in Notification, where: n.recipient_id == ^user_id))
  end

  @doc """
  Mark the user's notifications `ids` read, in one statement: what the
  notifications page does with those that arrive while it is open, and a
  client with those it showed. Others' ids are skipped, and so are those
  already read. `{marked, unread_count}`.
  """
  @spec mark_notifications_read(user_id(), [Ecto.UUID.t()]) ::
          {non_neg_integer(), non_neg_integer()}
  def mark_notifications_read(user_id, []) when is_binary(user_id),
    do: {0, count_unread_notifications(user_id)}

  def mark_notifications_read(user_id, ids) when is_binary(user_id) and is_list(ids) do
    mark_read(
      user_id,
      from(n in Notification, where: n.recipient_id == ^user_id and n.id in ^ids)
    )
  end

  # The unread ones of `query` marked read, and the ids marked said on the
  # user's topic with what is left unread: `{marked, unread_count}`.
  defp mark_read(user_id, query) do
    {marked, ids} =
      query
      |> where([n], n.read == false)
      |> Repo.in_lock_order()
      |> select([n], n.id)
      |> Repo.update_all(set: [read: true, updated_at: DateTime.utc_now(:second)])

    if marked > 0,
      do: {marked, read_moved(user_id, ids)},
      else: {0, count_unread_notifications(user_id)}
  end

  # After the cache is dropped, so the count is the one after the write.
  # Answers it.
  defp read_moved(user_id, ids) do
    invalidate_notifications_cache(user_id)
    unread = count_unread_notifications(user_id)
    broadcast_user(user_id, {:notifications_read, %{ids: ids, unread_count: unread}})
    unread
  end

  @doc "Get a single notification by ID."
  @spec get_notification(Ecto.UUID.t()) :: Notification.t() | nil
  @decorate cacheable(
              key: {:notifications, :get, notification_row_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_notification(id) do
    Repo.get_uuid(Notification, id)
  end

  @doc "Get a single notification by ID (raises if not found)."
  @spec get_notification!(Ecto.UUID.t()) :: Notification.t()
  def get_notification!(id) do
    case get_notification(id) do
      %Notification{} = notification -> notification
      nil -> raise Ecto.NoResultsError, queryable: Notification
    end
  end

  # ---------------------------------------------------------------------------
  # Admin queries (all notifications, with optional filters)
  # ---------------------------------------------------------------------------

  @doc """
  List all notifications (admin), with optional filters.

  ## Filters (map with string keys)

  - `"recipient_id"` / `"user_id"` – filter by recipient user ID
  - `"sender_id"` – filter by sender user ID
  - `"title"` – partial (LIKE) match on title

  ## Options

  - `:page` – page number (default 1)
  - `:page_size` – results per page (default 25)
  """
  @spec list_all_notifications(map(), keyword()) :: [Notification.t()]
  def list_all_notifications(filters \\ %{}, opts \\ []) do
    Notification
    |> apply_admin_filters(filters)
    |> order_by([n], desc: n.inserted_at, desc: n.id)
    |> Gamend.Query.page(opts)
    |> preload([:sender, :recipient])
    |> Repo.all()
  end

  @doc "Count all notifications matching the given filters (admin)."
  @spec count_all_notifications(map()) :: non_neg_integer()
  def count_all_notifications(filters \\ %{}) do
    Notification
    |> apply_admin_filters(filters)
    |> select([n], count(n.id))
    |> Repo.one() || 0
  end

  defp apply_admin_filters(query, filters) when is_map(filters) do
    query
    |> maybe_filter_recipient(filters)
    |> maybe_filter_sender(filters)
    |> maybe_filter_title(filters)
  end

  defp maybe_filter_recipient(query, filters) do
    recipient_id =
      Map.get(filters, "recipient_id") || Map.get(filters, "user_id")

    case Gamend.UUIDv7.cast_or_nil(recipient_id) do
      nil -> query
      id -> where(query, [n], n.recipient_id == ^id)
    end
  end

  defp maybe_filter_sender(query, filters) do
    case Gamend.UUIDv7.cast_or_nil(Map.get(filters, "sender_id")) do
      nil -> query
      id -> where(query, [n], n.sender_id == ^id)
    end
  end

  defp maybe_filter_title(query, filters) do
    case Map.get(filters, "title") do
      nil ->
        query

      "" ->
        query

      title ->
        pattern = "%#{Repo.escape_like(title)}%"
        where(query, [n], fragment("? LIKE ? ESCAPE '\\'", n.title, ^pattern))
    end
  end

  @doc """
  Admin: create a notification from any sender to any recipient (no friendship check).
  """
  @spec admin_create_notification(user_id(), user_id(), map()) ::
          {:ok, Notification.t()} | {:error, Ecto.Changeset.t()}
  def admin_create_notification(sender_id, recipient_id, attrs)
      when is_binary(sender_id) and is_binary(recipient_id) do
    upsert_notification(sender_id, recipient_id, attrs)
  end

  @doc """
  The notification group (`Gamend.Notifications.Preferences`) a notification
  belongs to: the one `notify/3` named, else its type's. nil for one in no group.
  """
  @spec group_of(Notification.t()) :: String.t() | nil
  def group_of(%{metadata: metadata}) do
    metadata = if is_map(metadata), do: metadata, else: %{}

    # Only `notify/3` names a group (`upsert_notification/4` drops a client's),
    # but rows written before 2026-11-13 may carry anything: a key nobody
    # declares, or not a string at all.
    case metadata["group"] do
      group when is_binary(group) and group != "" ->
        case Preferences.group(group) do
          %{key: key} -> key
          nil -> Preferences.group_for_type(metadata["type"])
        end

      _none ->
        Preferences.group_for_type(metadata["type"])
    end
  end

  @doc """
  Tell a user something the SERVER has to say (a streak about to end, a class
  result), through the channels they chose for `group`
  (`Gamend.Notifications.Preferences`): the in-app row, a push to their
  devices, an email. A channel they turned off is skipped.

  `attrs`: `"title"` (required), `"content"`, `"type"` (a declared code,
  `Gamend.Notifications.Types`), `"url"` (a path on this site the
  notification leads to), and for the email `"subject"` and `"text"`
  (default: the title and the content). `"email_now" => true` sends the email
  at once in a group that sends digests (`Gamend.Notifications.Digest`).
  `"site_only" => true` writes the row and sends nothing else: no push and no
  email, for what the reader only likes to know (a build done). `"batch"`
  (an announcement's id) groups its emails and pushes on the admin's Sent
  card (`Gamend.Sent`).

  The in-app row is the user's own (sender = recipient), so repeating a title
  refreshes the one row rather than stacking. Returns the channels it went
  out on.
  """
  @spec notify(user_id() | User.t(), String.t(), map()) ::
          {:ok, [String.t()]} | {:error, :not_found}
  def notify(%User{} = user, group, attrs) when is_binary(group) and is_map(attrs),
    do: {:ok, deliver_notice(user, group_key(group), attrs)}

  def notify(user_id, group, attrs)
      when is_binary(user_id) and is_binary(group) and is_map(attrs) do
    case Gamend.Accounts.get_user(user_id) do
      nil -> {:error, :not_found}
      user -> {:ok, deliver_notice(user, group_key(group), attrs)}
    end
  end

  # A core group a host's group `includes` goes out in the host's.
  defp group_key(group) do
    case Preferences.group(group) do
      %{key: key} -> key
      nil -> group
    end
  end

  defp deliver_notice(%User{id: user_id} = user, group, attrs) do
    metadata =
      %{"type" => attrs["type"], "url" => attrs["url"]}
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

    row = %{
      "title" => attrs["title"],
      "content" => attrs["content"] || "",
      "metadata" => metadata
    }

    in_app? =
      Preferences.enabled?(user, group, NotificationChannel.in_app()) and
        match?(
          {:ok, _},
          upsert_notification(user_id, user_id, row, fan_out: false, group: group)
        )

    site_only? = attrs["site_only"] == true

    push? =
      not site_only? and Preferences.enabled?(user, group, NotificationChannel.push()) and
        push_message(user_id, row, "notify-#{group}", group: group, batch: attrs["batch"])

    email? =
      not site_only? and Preferences.enabled?(user, group, NotificationChannel.email()) and
        enqueue_email(user, group, attrs)

    for {channel, true} <- [
          {NotificationChannel.in_app(), in_app?},
          {NotificationChannel.push(), push?},
          {NotificationChannel.email(), email?}
        ],
        do: channel
  end

  @doc """
  Admin: tell every player the same thing at once (`attrs` as `notify/3`
  takes them: `"title"`, `"content"`, `"url"`, `"site_only"`), in the
  "News" group, so each player's choices for it apply.
  Delivery runs in the background (`Gamend.Notifications.Announcements`);
  answers how many accounts it is going to.
  """
  @spec announce_to_all(map()) ::
          {:ok, non_neg_integer()} | {:error, Ecto.Changeset.t()}
  def announce_to_all(attrs) when is_map(attrs), do: Announcements.send_to_all(attrs)

  # The email is the web app's to build (it knows the site's URL and signs the
  # unsubscribe link), so core queues its job by the worker's name. A job made
  # by name carries none of the worker's own options, so the uniqueness is
  # here: one email per user, group and subject an hour. A queue's standing
  # alert ("3 reports are waiting") changes its text with every item, and
  # would otherwise mail once per item; the site's row keeps the count. A
  # group with `email_every` waits for its digest instead (`Digest`).
  @email_worker "GamendWeb.Workers.NotificationEmail"
  @email_unique [period: 3600, fields: [:worker, :args], keys: [:user_id, :group, :subject]]

  defp enqueue_email(%{email: email} = user, group, attrs) when is_binary(email) do
    if attrs["email_now"] != true and Preferences.digest?(group, attrs["type"]),
      do: match?({:ok, _}, Digest.add(user.id, group, attrs)),
      else: enqueue_email_now(user, group, attrs)
  end

  defp enqueue_email(_user, _group, _attrs), do: false

  defp enqueue_email_now(user, group, attrs) do
    args =
      Map.reject(
        %{
          "user_id" => user.id,
          "group" => group,
          "subject" => attrs["subject"] || attrs["title"],
          "text" => attrs["text"] || attrs["content"] || "",
          "image" => attrs["image"],
          "url" => attrs["url"],
          "batch" => attrs["batch"]
        },
        fn {_k, v} -> is_nil(v) end
      )

    job =
      Oban.Job.new(args,
        worker: @email_worker,
        queue: :mailers,
        max_attempts: 5,
        unique: @email_unique
      )

    match?({:ok, _}, Oban.insert(job))
  end

  @doc "Admin: delete a single notification by ID (no ownership check)."
  @spec admin_delete_notification(Ecto.UUID.t()) ::
          {:ok, Notification.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def admin_delete_notification(id) when is_binary(id) do
    case get_notification(id) do
      nil ->
        {:error, :not_found}

      notification ->
        case Repo.delete(notification) do
          {:ok, deleted} ->
            deleted_moved(deleted.recipient_id, not deleted.read)
            {:ok, deleted}

          error ->
            error
        end
    end
  end

  # ---------------------------------------------------------------------------
  # Commands
  # ---------------------------------------------------------------------------

  @doc """
  Send a notification to a friend.

  `sender_id` is the authenticated user. `attrs` must include:
  - `"user_id"` or `"recipient_id"` – the target friend's user ID
  - `"title"` – required
  - `"content"` – optional
  - `"metadata"` – optional map

  Returns `{:error, :not_friends}` when the target is not an accepted friend,
  `:missing_recipient` without a target, `:cannot_notify_self` for the sender
  themselves, `:too_many_notifications` when the recipient's inbox is at
  `max_notifications_per_user`, or the changeset.
  """
  @spec send_notification(user_id(), map()) ::
          {:ok, Notification.t()}
          | {:error,
             :missing_recipient
             | :cannot_notify_self
             | :not_friends
             | :too_many_notifications
             | Ecto.Changeset.t()}
  def send_notification(sender_id, attrs) when is_binary(sender_id) and is_map(attrs) do
    recipient_id = get_recipient_id(attrs)

    cond do
      is_nil(recipient_id) ->
        {:error, :missing_recipient}

      recipient_id == sender_id ->
        {:error, :cannot_notify_self}

      not friends?(sender_id, recipient_id) ->
        {:error, :not_friends}

      true ->
        max = Gamend.Limits.get(:max_notifications_per_user)

        # The cached count only refuses early; the cap holds in `send_capped/4`.
        if count_notifications(recipient_id) >= max do
          {:error, :too_many_notifications}
        else
          send_capped(sender_id, recipient_id, attrs, max)
        end
    end
  end

  # The count and the write under the recipient's lock: counted before it,
  # every send of a burst saw the same room and all of them inserted. The
  # cache, the broadcast and the push follow the commit, outside the lock.
  defp send_capped(sender_id, recipient_id, attrs, max) do
    Gamend.Lock.serialize(@inbox_lock, recipient_id, fn ->
      received =
        Repo.one(from(n in Notification, where: n.recipient_id == ^recipient_id, select: count()))

      if received >= max, do: Repo.rollback(:too_many_notifications)

      case write_notification(sender_id, recipient_id, attrs, nil) do
        {:ok, notification} -> notification
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, notification} ->
        announce(notification, sender_id, recipient_id, [])
        {:ok, notification}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Delete notifications by IDs, scoped to the recipient (owner).

  Only notifications belonging to `user_id` will be deleted.
  Returns `{deleted_count, nil}`.
  """
  @spec delete_notifications(user_id(), [Ecto.UUID.t()]) :: {non_neg_integer(), nil}
  def delete_notifications(user_id, ids)
      when is_binary(user_id) and is_list(ids) do
    delete_received(
      user_id,
      from(n in Notification, where: n.recipient_id == ^user_id and n.id in ^ids)
    )
  end

  @doc "Delete every notification `user_id` received, in one statement. Returns `{deleted_count, nil}`."
  @spec delete_all_notifications(user_id()) :: {non_neg_integer(), nil}
  def delete_all_notifications(user_id) when is_binary(user_id),
    do: delete_received(user_id, from(n in Notification, where: n.recipient_id == ^user_id))

  # `query`'s rows of `user_id`'s deleted, and the unread count told when
  # one of them was unread.
  defp delete_received(user_id, query) do
    {deleted, reads} =
      query |> Repo.in_lock_order(:update) |> select([n], n.read) |> Repo.delete_all()

    deleted_moved(user_id, false in reads)
    {deleted, nil}
  end

  # Notifications of `user_id`'s gone: the cache dropped, and with an unread
  # one among them its connections told the count (`notifications_read`, no
  # ids: none was read).
  defp deleted_moved(user_id, true), do: read_moved(user_id, [])
  defp deleted_moved(user_id, false), do: invalidate_notifications_cache(user_id)

  @doc """
  Delete all notifications from `sender_id` to `recipient_id` with the given `title`.
  Used internally to retract system-generated notifications (e.g. friend request cancelled).
  """
  @spec delete_notification_by(user_id(), user_id(), String.t()) :: {non_neg_integer(), nil}
  def delete_notification_by(sender_id, recipient_id, title)
      when is_binary(sender_id) and is_binary(recipient_id) and is_binary(title) do
    result =
      delete_received(
        recipient_id,
        from(n in Notification,
          where:
            n.sender_id == ^sender_id and n.recipient_id == ^recipient_id and
              n.title == ^title
        )
      )

    invalidate_notifications_cache(sender_id)
    result
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # Upsert a notification: on conflict (same sender, recipient, title),
  # replace content, metadata, and read flag so the user sees the latest.
  #
  # The group decides who may switch the notice off and whether it mails at
  # once, so it is the server's: only `notify/3` names one (`opts[:group]`),
  # and a `"group"` or `"email_now"` in the caller's metadata is dropped. A
  # friend's `"group" => "account"` was mailed past every opt-out.
  defp upsert_notification(sender_id, recipient_id, attrs, opts \\ []) do
    case write_notification(sender_id, recipient_id, attrs, Keyword.get(opts, :group)) do
      {:ok, notification} ->
        announce(notification, sender_id, recipient_id, opts)
        {:ok, notification}

      error ->
        error
    end
  end

  defp write_notification(sender_id, recipient_id, attrs, group) do
    {attrs, metadata} = server_owned_metadata(attrs, group)
    content = Map.get(attrs, "content") || Map.get(attrs, :content, "")
    icon_url = Map.get(attrs, "icon_url") || Map.get(attrs, :icon_url)

    %Notification{}
    |> Notification.changeset(attrs)
    |> Ecto.Changeset.put_change(:sender_id, sender_id)
    |> Ecto.Changeset.put_change(:recipient_id, recipient_id)
    |> Repo.insert(
      on_conflict: [
        set: [
          content: content,
          icon_url: icon_url,
          metadata: metadata,
          read: false,
          updated_at: DateTime.utc_now(:second)
        ]
      ],
      conflict_target: {:unsafe_fragment, "(sender_id, recipient_id, title)"},
      returning: true
    )
  end

  defp announce(notification, sender_id, recipient_id, opts) do
    invalidate_notifications_cache(recipient_id)
    invalidate_notifications_cache(sender_id)
    broadcast_user(recipient_id, {:notification_created, notification})
    if Keyword.get(opts, :fan_out, true), do: push_notification(notification)
    :ok
  end

  @server_metadata ["group", "email_now", :group, :email_now]

  # The attrs with their metadata cleaned (kept under the key they came in,
  # since `cast/3` refuses a map that mixes atom and string keys), and the
  # metadata the conflict update writes.
  defp server_owned_metadata(attrs, group) do
    {key, metadata} =
      cond do
        Map.has_key?(attrs, "metadata") -> {"metadata", attrs["metadata"]}
        Map.has_key?(attrs, :metadata) -> {:metadata, attrs[:metadata]}
        true -> {"metadata", nil}
      end

    metadata =
      case {metadata, group} do
        {%{} = metadata, nil} ->
          Map.drop(metadata, @server_metadata)

        {%{} = metadata, group} ->
          metadata |> Map.drop(@server_metadata) |> Map.put("group", group)

        {nil, nil} ->
          nil

        {nil, group} ->
          %{"group" => group}

        # Not a map: the changeset refuses it.
        {other, _group} ->
          other
      end

    if is_nil(metadata),
      do: {attrs, %{}},
      else: {Map.put(attrs, key, metadata), metadata}
  end

  # Best-effort bridge to push so an offline recipient still gets pinged:
  # runs after the row is committed and broadcast, and its outcome never
  # affects the notification (delivery itself is queued jobs). The cached
  # has-live-tokens check keeps the common no-device case free.
  #
  # The recipient's choices apply: a notification whose type belongs to a
  # group (`Preferences.group_for_type/1`) is pushed only when they left that
  # group's push on, and emailed when they turned its email on. One with no
  # group (a moderator's notice) is pushed as it always was.
  defp push_notification(%Notification{recipient_id: recipient_id} = notification) do
    metadata = notification.metadata || %{}
    group = group_of(notification)

    row = %{
      "title" => notification.title,
      "content" => notification.content,
      "metadata" => Map.put(metadata, "notification_id", notification.id)
    }

    if is_nil(group) do
      # One collapse id per notification row, so the re-upserted rows (chat
      # previews) replace their earlier push instead of stacking.
      push_message(recipient_id, row, "notif-#{notification.id}", [])
    else
      user = Gamend.Accounts.get_user(recipient_id)

      if Preferences.enabled?(user, group, NotificationChannel.push()),
        do: push_message(recipient_id, row, "notif-#{notification.id}", group: group)

      if Preferences.enabled?(user, group, NotificationChannel.email()),
        do:
          enqueue_email(user, group, %{
            "title" => notification.title,
            "content" => notification.content,
            "type" => metadata["type"],
            "url" => metadata["url"]
          })
    end

    :ok
  end

  # Whether a push went out: false when the user has no device to take it.
  # `sent`: the group and announcement the push is recorded under (`Gamend.Sent`).
  defp push_message(user_id, %{"title" => title} = row, collapse_key, sent) do
    if Gamend.Push.user_has_live_tokens?(user_id) do
      alias Gamend.Push.Message

      # Byte-safe truncation: notification titles/content allow more than the
      # push byte caps (and titles are personalized, so multibyte names can
      # exceed the cap even at equal char limits) — a push must degrade to a
      # shorter preview, never be dropped by validation.
      _ =
        Gamend.Push.send_to_user(
          user_id,
          %{
            "title" => Message.truncate(title, Gamend.Limits.get(:max_push_title)),
            "body" => Message.truncate(row["content"] || "", Gamend.Limits.get(:max_push_body)),
            "data" => Map.take(row["metadata"] || %{}, ["type", "url", "notification_id"]),
            "collapse_key" => collapse_key
          },
          Keyword.put(sent, :kind, SentKind.notification())
        )

      true
    else
      false
    end
  end

  @doc """
  Create a chat notification for a recipient.

  Unlike `send_notification/2`, this does not require friendship — it is
  intended for system-generated notifications triggered by new chat messages.

  Uses upsert semantics: if a notification with the same
  `(sender_id, recipient_id, title)` already exists, its content and metadata
  are updated (so the user sees the latest message preview).
  """
  @spec create_chat_notification(user_id(), user_id(), map()) ::
          {:ok, Notification.t()} | {:error, term()}
  def create_chat_notification(sender_id, recipient_id, attrs)
      when is_binary(sender_id) and is_binary(recipient_id) do
    # Build the initial metadata with message_count = 1
    base_metadata = Map.get(attrs, "metadata", %{})
    metadata_with_count = Map.put(base_metadata, "message_count", 1)
    attrs_with_count = Map.put(attrs, "metadata", metadata_with_count)

    changeset =
      %Notification{}
      |> Notification.changeset(attrs_with_count)
      |> Ecto.Changeset.put_change(:sender_id, sender_id)
      |> Ecto.Changeset.put_change(:recipient_id, recipient_id)

    content = Map.get(attrs, "content", "")
    now = DateTime.utc_now(:second)

    on_conflict_query = chat_notification_on_conflict(content, now)

    # `returning: true`: on a conflict the row is the stored one (its id, its
    # count), not the struct this insert built, so a reader can mark it read.
    changeset
    |> Repo.insert(
      on_conflict: on_conflict_query,
      conflict_target: {:unsafe_fragment, "(sender_id, recipient_id, title)"},
      returning: true
    )
    |> case do
      {:ok, notification} ->
        invalidate_notifications_cache(recipient_id)
        invalidate_notifications_cache(sender_id)
        broadcast_user(recipient_id, {:notification_created, notification})
        push_notification(notification)
        {:ok, notification}

      error ->
        error
    end
  end

  # Build the ON CONFLICT update query for chat notifications.
  # Uses adapter-specific JSON functions: Postgres uses jsonb_set / ->>
  # while SQLite uses json_set / json_extract.
  defp chat_notification_on_conflict(content, now) do
    if AdvisoryLock.postgres?() do
      from(n in Notification,
        update: [
          set: [
            content: ^content,
            metadata:
              fragment(
                "jsonb_set(COALESCE(?, '{}'::jsonb), '{message_count}', to_jsonb(COALESCE((?->>'message_count')::integer, 0) + 1))",
                n.metadata,
                n.metadata
              ),
            read: false,
            updated_at: ^now
          ]
        ]
      )
    else
      from(n in Notification,
        update: [
          set: [
            content: ^content,
            metadata:
              fragment(
                "json_set(?, '$.message_count', COALESCE(json_extract(?, '$.message_count'), 0) + 1)",
                n.metadata,
                n.metadata
              ),
            read: false,
            updated_at: ^now
          ]
        ]
      )
    end
  end

  defp get_recipient_id(attrs) do
    raw =
      Map.get(attrs, "user_id") ||
        Map.get(attrs, :user_id) ||
        Map.get(attrs, "recipient_id") ||
        Map.get(attrs, :recipient_id)

    case raw do
      nil -> nil
      id when is_binary(id) -> id
      _ -> nil
    end
  end

  defp friends?(a, b) when is_binary(a) and is_binary(b) do
    Friends.friends?(a, b)
  end
end
