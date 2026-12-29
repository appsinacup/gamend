defmodule Gamend.Chat do
  @moduledoc """
  Context for chat messaging across lobbies, groups, and friend DMs.

  ## Chat types

    * `"lobby"` — messages within a lobby. `chat_ref_id` is the lobby id.
    * `"group"` — messages within a group. `chat_ref_id` is the group id.
    * `"friend"` — direct messages between two friends. `chat_ref_id` is the
      other user's id (each user stores the *other* user's id so queries work
      symmetrically).

  ## PubSub topics

    * `"chat:lobby:<id>"` — lobby chat events
    * `"chat:group:<id>"` — group chat events
    * `"chat:friend:<low>:<high>"` — friend DM events (sorted pair of user ids)

  ## Hooks

    * `before_chat_message/2` — pipeline hook `(user, attrs)` → `{:ok, attrs}` | `{:error, reason}`
    * `after_chat_message/1` — fire-and-forget after a message is persisted
  """

  import Ecto.Query

  use Nebulex.Caching, cache: Gamend.Cache

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Chat.Message
  alias Gamend.Chat.Moderation
  alias Gamend.Chat.ReadCursor
  alias Gamend.Chat.Reports
  alias Gamend.Repo

  require Logger
  require Gamend.Chat.ChatType, as: ChatType
  require Gamend.Notifications.NotificationType, as: NotificationType
  require Gamend.SortKey, as: SortKey

  @metadata "metadata"

  @typedoc "Why `authorize_access/3` refuses a player a conversation."
  @type access_error ::
          :invalid_chat_ref
          | :invalid_chat_type
          | :not_in_lobby
          | :not_in_group
          | :not_in_party
          | :not_friends
          | :blocked

  @typedoc """
  Why `send_message/2` refuses a message: the conversation's refusal, slow
  mode, a mute, a blocked word, the `before_chat_message` hook's veto (its
  reason wrapped), or the changeset.
  """
  @type send_error ::
          access_error()
          | :slowdown
          | :muted
          | :blocked_content
          | :user_not_found
          | {:hook_rejected, term()}
          | Ecto.Changeset.t()

  # ---------------------------------------------------------------------------
  # Cache helpers
  # ---------------------------------------------------------------------------

  defp chat_version(chat_type, chat_ref_id) do
    Gamend.Cache.get!({:chat, :version, chat_type, chat_ref_id}) || 1
  end

  # Global row-version for get_message/1 (no chat_type/ref available at read time).
  defp message_row_version, do: Gamend.Cache.get!({:chat, :message_version}) || 1
  defp bump_message_row, do: Gamend.Cache.bump_version({:chat, :message_version})

  defp invalidate_chat_cache(chat_type, chat_ref_id) do
    Gamend.Async.run(fn ->
      _ = Gamend.Cache.bump_version({:chat, :version, chat_type, chat_ref_id})
      _ = bump_message_row()
      :ok
    end)

    :ok
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @doc "Subscribe to chat events for a lobby."
  @spec subscribe_lobby_chat(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_lobby_chat(lobby_id),
    do: Phoenix.PubSub.subscribe(Gamend.PubSub, "chat:lobby:#{lobby_id}")

  @doc "Unsubscribe from lobby chat events."
  @spec unsubscribe_lobby_chat(Ecto.UUID.t()) :: :ok
  def unsubscribe_lobby_chat(lobby_id),
    do: Phoenix.PubSub.unsubscribe(Gamend.PubSub, "chat:lobby:#{lobby_id}")

  @doc "Subscribe to chat events for a group."
  @spec subscribe_group_chat(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_group_chat(group_id),
    do: Phoenix.PubSub.subscribe(Gamend.PubSub, "chat:group:#{group_id}")

  @doc "Unsubscribe from group chat events."
  @spec unsubscribe_group_chat(Ecto.UUID.t()) :: :ok
  def unsubscribe_group_chat(group_id),
    do: Phoenix.PubSub.unsubscribe(Gamend.PubSub, "chat:group:#{group_id}")

  @doc "Subscribe to chat events for a friend DM conversation."
  @spec subscribe_friend_chat(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_friend_chat(user_a_id, user_b_id) do
    {low, high} = friend_pair(user_a_id, user_b_id)
    Phoenix.PubSub.subscribe(Gamend.PubSub, "chat:friend:#{low}:#{high}")
  end

  @doc "Unsubscribe from friend DM chat events."
  @spec unsubscribe_friend_chat(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def unsubscribe_friend_chat(user_a_id, user_b_id) do
    {low, high} = friend_pair(user_a_id, user_b_id)
    Phoenix.PubSub.unsubscribe(Gamend.PubSub, "chat:friend:#{low}:#{high}")
  end

  @doc "Subscribe to chat events for a party."
  @spec subscribe_party_chat(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_party_chat(party_id),
    do: Phoenix.PubSub.subscribe(Gamend.PubSub, "chat:party:#{party_id}")

  @doc "Unsubscribe from party chat events."
  @spec unsubscribe_party_chat(Ecto.UUID.t()) :: :ok
  def unsubscribe_party_chat(party_id),
    do: Phoenix.PubSub.unsubscribe(Gamend.PubSub, "chat:party:#{party_id}")

  defp broadcast_chat(chat_type, chat_ref_id, sender_id, event) do
    topic = chat_topic(chat_type, chat_ref_id, sender_id)
    Gamend.Broadcast.publish(topic, event)

    # For friend DMs, also broadcast to the recipient's user topic so the
    # UserChannel can forward the message without subscribing to every pair.
    if chat_type == ChatType.friend() do
      Gamend.Broadcast.publish("user:#{chat_ref_id}", event)
    end
  end

  defp chat_topic(ChatType.lobby(), lobby_id, _sender_id), do: "chat:lobby:#{lobby_id}"
  defp chat_topic(ChatType.group(), group_id, _sender_id), do: "chat:group:#{group_id}"
  defp chat_topic(ChatType.party(), party_id, _sender_id), do: "chat:party:#{party_id}"

  defp chat_topic(ChatType.friend(), friend_id, sender_id) do
    {low, high} = friend_pair(sender_id, friend_id)
    "chat:friend:#{low}:#{high}"
  end

  defp friend_pair(a, b) when a < b, do: {a, b}
  defp friend_pair(a, b), do: {b, a}

  # ---------------------------------------------------------------------------
  # Send message
  # ---------------------------------------------------------------------------

  @doc """
  Send a chat message.

  ## Parameters

    * `scope` — `%{user: %User{}}` (current_scope)
    * `attrs` — map with `"chat_type"`, `"chat_ref_id"`, `"content"`, optional `"metadata"`

  ## Returns

    * `{:ok, %Message{}}` on success
    * `{:error, reason}` on failure, `t:send_error/0`

  Moderation runs before the `before_chat_message` hook: a muted sender is
  rejected with `{:error, :muted}` and a blocked word with
  `{:error, :blocked_content}`, so a plugin never sees a message core already
  refused. The hook can then modify attrs or reject the message itself, which
  answers `{:error, {:hook_rejected, reason}}`. The `after_chat_message` hook
  fires asynchronously after the message is persisted.
  """
  @spec send_message(map(), map()) :: {:ok, Message.t()} | {:error, send_error()}
  def send_message(%{user: %User{id: sender_id}}, attrs) when is_map(attrs) do
    with :ok <- validate_chat_ref(attrs),
         :ok <- validate_chat_access(sender_id, attrs),
         :ok <- check_slowdown(sender_id, attrs),
         :ok <- check_mute(sender_id, attrs),
         {:ok, attrs, flagged} <- apply_word_filter(attrs),
         {:ok, attrs} <- run_before_hook(sender_id, attrs) do
      do_send_message(sender_id, attrs, flagged)
    end
  end

  # A missing or malformed id would reach the membership queries as nil, which
  # Ecto refuses to compare.
  defp validate_chat_ref(attrs) do
    if is_binary(attr(attrs, "chat_ref_id")), do: :ok, else: {:error, :invalid_chat_ref}
  end

  # ---------------------------------------------------------------------------
  # Moderation enforcement
  # ---------------------------------------------------------------------------

  defp check_mute(sender_id, attrs) do
    if Moderation.muted?(sender_id, attr(attrs, "chat_type"), attr(attrs, "chat_ref_id")) do
      {:error, :muted}
    else
      :ok
    end
  end

  # `stored_metadata` is an edited message's own: an edit that sends no
  # metadata keeps it when the filter marks the message flagged.
  defp apply_word_filter(attrs, stored_metadata \\ %{}) do
    original = attr(attrs, "content")

    case Moderation.check_content(original) do
      # Pinned so a masked message still takes the branch that writes it back.
      {:ok, ^original, []} ->
        {:ok, attrs, []}

      {:ok, content, flagged} ->
        attrs = attrs |> put_attr("content", content) |> mark_flagged(flagged, stored_metadata)
        {:ok, attrs, flagged}

      {:error, :blocked_content} ->
        {:error, :blocked_content}
    end
  end

  defp mark_flagged(attrs, [], _stored_metadata), do: attrs

  defp mark_flagged(attrs, _flagged, stored_metadata) do
    metadata = attr(attrs, @metadata) || stored_metadata || %{}
    put_attr(attrs, @metadata, Map.put(metadata, "flagged", true))
  end

  # Callers pass string keys over HTTP and atom keys from plugins.
  @attr_atoms %{
    "chat_type" => :chat_type,
    "chat_ref_id" => :chat_ref_id,
    "content" => :content,
    "metadata" => :metadata
  }

  defp attr(attrs, key) do
    Map.get(attrs, key) || Map.get(attrs, Map.fetch!(@attr_atoms, key))
  end

  defp put_attr(attrs, key, value) do
    atom_key = Map.fetch!(@attr_atoms, key)

    if Map.has_key?(attrs, atom_key) do
      Map.put(attrs, atom_key, value)
    else
      Map.put(attrs, key, value)
    end
  end

  defp run_before_hook(sender_id, attrs) do
    case Accounts.get_user(sender_id) do
      nil ->
        {:error, :user_not_found}

      user ->
        case Gamend.Hooks.internal_call(:before_chat_message, [user, attrs]) do
          {:ok, attrs} -> {:ok, attrs}
          {:error, reason} -> {:error, {:hook_rejected, reason}}
        end
    end
  end

  defp do_send_message(sender_id, attrs, flagged) do
    changeset =
      %Message{sender_id: sender_id}
      |> Message.changeset(attrs)

    case Repo.insert(changeset) do
      {:ok, message} ->
        message = Repo.preload(message, :sender)
        chat_type = message.chat_type
        chat_ref_id = message.chat_ref_id

        invalidate_chat_cache(chat_type, chat_ref_id)
        broadcast_chat(chat_type, chat_ref_id, sender_id, {:chat_message_created, message})

        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_chat_message, [message])
          Gamend.Quests.report_event(sender_id, "chat_message")
          send_chat_notifications(message)
          # The filter runs before the insert, so a flagged message only has an
          # id to report against once it is committed.
          if flagged != [], do: Reports.report_flagged_message(message, flagged)
        end)

        {:ok, message}

      {:error, _changeset} = err ->
        err
    end
  end

  # Titles double as the consolidation key.
  #
  # `create_chat_notification/3` upserts on `(sender_id, recipient_id, title)`
  # and these set sender == recipient, so the title alone decides which
  # notifications merge. With one phrasing for every type, a *user-chosen name*
  # would be the key: a group or lobby named "friends" would produce "New
  # messages from friends", the same slot as the friend-DM notification, and
  # the two would merge, accumulating each other's `message_count` and
  # overwriting each other's routing metadata, so tapping the notification
  # would open the wrong conversation.
  #
  # Each chat type has its own phrasing, so no name can reach another type's
  # slot. Group titles are unique, so a group name is safe to keep. Lobby and
  # party titles are not unique — but a user is in at most one lobby and one
  # party at a time (`users.lobby_id`, `users.party_id`), so those consolidate
  # by type and carry the id in metadata.
  defp send_chat_notifications(message) do
    case message.chat_type do
      ChatType.friend() ->
        # Consolidated: one notification per recipient for ALL friend DMs
        # Use recipient_id as sender_id so upsert groups all friend messages together
        recipient_id = message.chat_ref_id

        notify_chat(recipient_id, %{
          "title" => "New messages from friends",
          "content" => "",
          "metadata" => %{
            "type" => NotificationType.chat_friend(),
            "chat_type" => ChatType.friend()
          }
        })

      ChatType.group() ->
        group = Gamend.Groups.get_group(message.chat_ref_id)
        group_name = (group && group.title) || "Group #{message.chat_ref_id}"

        # Ids only. This used `get_group_members/1`, which preloads every
        # member's full user row — for a group at the default 10,000-member cap
        # that is 10,000 rows loaded to read one column from each, before the
        # per-recipient loop below even starts.
        member_ids = Gamend.Groups.group_member_ids(message.chat_ref_id)

        for member_id <- member_ids, member_id != message.sender_id do
          # Consolidated: one notification per recipient per group
          # Use recipient's own ID as sender_id so upsert groups all group messages together
          notify_chat(member_id, %{
            "title" => "New messages in group #{group_name}",
            "content" => "",
            "metadata" => %{
              "type" => NotificationType.chat_group(),
              "chat_type" => ChatType.group(),
              "group_id" => message.chat_ref_id
            }
          })
        end

      ChatType.lobby() ->
        lobby_users = Gamend.Lobbies.get_lobby_members(message.chat_ref_id)

        for user <- lobby_users, user.id != message.sender_id do
          # Consolidated: one notification per recipient per lobby
          notify_chat(user.id, %{
            "title" => "New messages in your lobby",
            "content" => "",
            "metadata" => %{
              "type" => NotificationType.chat_lobby(),
              "chat_type" => ChatType.lobby(),
              "lobby_id" => message.chat_ref_id
            }
          })
        end

      ChatType.party() ->
        send_party_chat_notifications(message)

      _ ->
        :ok
    end
  rescue
    error ->
      Logger.warning("Chat notification failed: #{inspect(error)}")
      :ok
  end

  defp send_party_chat_notifications(message) do
    alias Gamend.Parties

    members = Parties.get_party_members(message.chat_ref_id)

    for member <- members, member.id != message.sender_id do
      notify_chat(member.id, %{
        "title" => "New messages in your party",
        "content" => "",
        "metadata" => %{
          "type" => NotificationType.chat_party(),
          "chat_type" => ChatType.party(),
          "party_id" => message.chat_ref_id
        }
      })
    end
  rescue
    error ->
      Logger.warning("Party chat notification failed: #{inspect(error)}")
      :ok
  end

  # Runs in a background task, so a rejected write has no caller to return to.
  # Log it: an unregistered `metadata["type"]` once dropped every chat
  # notification without a trace.
  defp notify_chat(recipient_id, attrs) do
    case Gamend.Notifications.create_chat_notification(recipient_id, recipient_id, attrs) do
      {:ok, _notification} ->
        :ok

      {:error, reason} ->
        Logger.warning("chat notification not delivered to #{recipient_id}: #{inspect(reason)}")
        :ok
    end
  end

  # ---------------------------------------------------------------------------
  # Access validation
  # ---------------------------------------------------------------------------

  @doc "Returns `:ok` when user can access the chat conversation."
  @spec authorize_access(Ecto.UUID.t(), String.t(), Ecto.UUID.t()) ::
          :ok | {:error, access_error()}
  def authorize_access(user_id, chat_type, chat_ref_id)
      when is_binary(user_id) and is_binary(chat_type) and is_binary(chat_ref_id) do
    validate_chat_access(user_id, %{chat_type: chat_type, chat_ref_id: chat_ref_id})
  end

  def authorize_access(_user_id, _chat_type, _chat_ref_id), do: {:error, :invalid_chat_ref}

  defp validate_chat_access(sender_id, %{
         "chat_type" => ChatType.lobby(),
         "chat_ref_id" => lobby_id
       }) do
    validate_chat_access(sender_id, %{chat_type: ChatType.lobby(), chat_ref_id: lobby_id})
  end

  defp validate_chat_access(sender_id, %{chat_type: ChatType.lobby(), chat_ref_id: lobby_id}) do
    case Accounts.get_user(sender_id) do
      %User{lobby_id: ^lobby_id} when lobby_id != nil -> :ok
      _ -> {:error, :not_in_lobby}
    end
  end

  defp validate_chat_access(sender_id, %{
         "chat_type" => ChatType.group(),
         "chat_ref_id" => group_id
       }) do
    validate_chat_access(sender_id, %{chat_type: ChatType.group(), chat_ref_id: group_id})
  end

  defp validate_chat_access(sender_id, %{chat_type: ChatType.group(), chat_ref_id: group_id}) do
    case Gamend.Groups.get_membership(group_id, sender_id) do
      nil -> {:error, :not_in_group}
      _member -> :ok
    end
  end

  defp validate_chat_access(sender_id, %{
         "chat_type" => ChatType.friend(),
         "chat_ref_id" => friend_id
       }) do
    validate_chat_access(sender_id, %{chat_type: ChatType.friend(), chat_ref_id: friend_id})
  end

  defp validate_chat_access(sender_id, %{chat_type: ChatType.friend(), chat_ref_id: friend_id}) do
    cond do
      Gamend.Friends.blocked?(sender_id, friend_id) ->
        {:error, :blocked}

      Gamend.Friends.friends?(sender_id, friend_id) ->
        :ok

      true ->
        {:error, :not_friends}
    end
  end

  defp validate_chat_access(sender_id, %{
         "chat_type" => ChatType.party(),
         "chat_ref_id" => party_id
       }) do
    validate_chat_access(sender_id, %{chat_type: ChatType.party(), chat_ref_id: party_id})
  end

  defp validate_chat_access(sender_id, %{chat_type: ChatType.party(), chat_ref_id: party_id}) do
    case Accounts.get_user(sender_id) do
      %User{party_id: ^party_id} when party_id != nil -> :ok
      _ -> {:error, :not_in_party}
    end
  end

  defp validate_chat_access(_sender_id, _attrs), do: {:error, :invalid_chat_type}

  # ---------------------------------------------------------------------------
  # Slowdown enforcement
  # ---------------------------------------------------------------------------

  defp check_slowdown(sender_id, %{"chat_type" => ChatType.group(), "chat_ref_id" => ref_id}) do
    group_id = ref_id

    case Gamend.Groups.get_group(group_id) do
      nil -> :ok
      group -> enforce_slowdown(sender_id, ChatType.group(), group_id, group.slowdown)
    end
  end

  defp check_slowdown(sender_id, %{"chat_type" => ChatType.lobby(), "chat_ref_id" => ref_id}) do
    lobby_id = ref_id

    case Gamend.Lobbies.get_lobby(lobby_id) do
      nil -> :ok
      lobby -> enforce_slowdown(sender_id, ChatType.lobby(), lobby_id, lobby.slowdown)
    end
  end

  defp check_slowdown(_sender_id, _attrs), do: :ok

  defp enforce_slowdown(_sender_id, _chat_type, _ref_id, slowdown)
       when is_nil(slowdown) or slowdown <= 0,
       do: :ok

  defp enforce_slowdown(sender_id, chat_type, ref_id, slowdown) do
    cutoff = DateTime.add(DateTime.utc_now(), -slowdown, :second)

    last_msg =
      from(m in Message,
        where:
          m.sender_id == ^sender_id and
            m.chat_type == ^chat_type and
            m.chat_ref_id == ^ref_id and
            m.inserted_at > ^cutoff,
        select: m.id,
        limit: 1
      )
      |> Repo.one()

    if last_msg do
      {:error, :slowdown}
    else
      :ok
    end
  end

  # ---------------------------------------------------------------------------
  # List messages (paginated, cached)
  # ---------------------------------------------------------------------------

  @doc """
  List messages for a chat conversation.

  ## Options

    * `:page` — page number (default 1)
    * `:page_size` — items per page (default 25)

  Returns a list of `%Message{}` structs ordered by `inserted_at` descending
  (newest first).
  """
  @spec list_messages(String.t(), Ecto.UUID.t(), keyword()) :: [Message.t()]
  def list_messages(chat_type, chat_ref_id, opts \\ []) do
    # Clamped here rather than in the query: `page` and `page_size` are part of
    # the cache key below, so an unclamped caller would mint an unbounded
    # number of distinct entries as well as reading an unbounded number of rows.
    page = Gamend.Limits.clamp_page(Keyword.get(opts, :page))
    page_size = Gamend.Limits.clamp_page_size(Keyword.get(opts, :page_size))
    offset = (page - 1) * page_size

    do_list_messages(chat_type, chat_ref_id, page, page_size, offset)
  end

  @decorate cacheable(
              key:
                {:chat, :list, chat_version(chat_type, chat_ref_id), chat_type, chat_ref_id, page,
                 page_size},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  defp do_list_messages(chat_type, chat_ref_id, page, page_size, _offset) do
    base_query(chat_type, chat_ref_id)
    |> order_by([m], desc: m.inserted_at, desc: m.id)
    |> Gamend.Query.page(page: page, page_size: page_size)
    |> preload(:sender)
    |> Repo.all()
  end

  @doc """
  List friend DM messages between two users.

  Convenience wrapper that queries messages in both directions.

  ## Options

    * `:page` — page number (default 1)
    * `:page_size` — items per page (default 25)
  """
  @spec list_friend_messages(String.t(), String.t(), keyword()) :: [Message.t()]
  def list_friend_messages(user_a_id, user_b_id, opts \\ []) do
    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 25)
    offset = (page - 1) * page_size

    from(m in Message,
      where:
        (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_a_id and
           m.chat_ref_id == ^user_b_id) or
          (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_b_id and
             m.chat_ref_id == ^user_a_id),
      order_by: [desc: m.inserted_at, desc: m.id],
      limit: ^page_size,
      offset: ^offset,
      preload: [:sender]
    )
    |> Repo.all()
  end

  # ---------------------------------------------------------------------------
  # Count helpers
  # ---------------------------------------------------------------------------

  @doc "Count total messages in a chat conversation."
  @spec count_messages(String.t(), Ecto.UUID.t()) :: non_neg_integer()
  def count_messages(chat_type, chat_ref_id) do
    base_query(chat_type, chat_ref_id)
    |> Repo.aggregate(:count, :id)
  end

  @doc "Count total friend DM messages between two users."
  @spec count_friend_messages(String.t(), String.t()) :: non_neg_integer()
  def count_friend_messages(user_a_id, user_b_id) do
    from(m in Message,
      where:
        (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_a_id and
           m.chat_ref_id == ^user_b_id) or
          (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_b_id and
             m.chat_ref_id == ^user_a_id)
    )
    |> Repo.aggregate(:count, :id)
  end

  defp base_query(ChatType.friend(), _chat_ref_id) do
    # For friend chats, callers should use list_friend_messages/3 instead
    from(m in Message, where: false)
  end

  defp base_query(chat_type, chat_ref_id) do
    from(m in Message,
      where: m.chat_type == ^chat_type and m.chat_ref_id == ^chat_ref_id
    )
  end

  # ---------------------------------------------------------------------------
  # Read cursors
  # ---------------------------------------------------------------------------

  @doc """
  Mark a chat conversation as read up to a given message id.

  Uses an upsert to create or update the read cursor, which only moves
  forward: marking an older message than the one it is on changes nothing and
  answers the cursor as it is. One that moves is told to the reader's own
  devices, and to no one else, as `{:chat_read, payload}` on `"user:<id>"`.

  Fails with the conversation's refusal (`t:access_error/0`),
  `:invalid_message` for a missing id, `:message_not_found`, or
  `:message_not_in_chat` for a message of another conversation.
  """
  @spec mark_read(Ecto.UUID.t(), String.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, ReadCursor.t()}
          | {:error,
             access_error()
             | :invalid_message
             | :message_not_found
             | :message_not_in_chat
             | Ecto.Changeset.t()}
  def mark_read(user_id, chat_type, chat_ref_id, message_id) do
    with :ok <- authorize_access(user_id, chat_type, chat_ref_id),
         :ok <- validate_read_message(user_id, chat_type, chat_ref_id, message_id) do
      case get_read_cursor(user_id, chat_type, chat_ref_id) do
        %ReadCursor{last_read_message_id: last_id} = cursor
        when is_binary(last_id) and last_id >= message_id ->
          {:ok, cursor}

        _behind ->
          move_read_cursor(user_id, chat_type, chat_ref_id, message_id)
      end
    end
  end

  defp move_read_cursor(user_id, chat_type, chat_ref_id, message_id) do
    attrs = %{
      chat_type: chat_type,
      chat_ref_id: chat_ref_id,
      last_read_message_id: message_id
    }

    # Validated above, but the message may be deleted before this lands.
    moved =
      Repo.rescue_foreign_key(:message_not_found, fn ->
        %ReadCursor{user_id: user_id}
        |> ReadCursor.changeset(attrs)
        |> Repo.insert(
          # Only ever forward. Set unconditionally, two marks racing (or
          # arriving out of order from different tabs) could leave it on an
          # older message — and `count_unread/3` then counts
          # everything after that one, so the badge climbs back up with no way for
          # the reader to clear it. Ids are UUIDv7, so lexicographic order is
          # chronological, which is what `count_unread/3`'s `m.id > ^last_id`
          # already relies on.
          on_conflict:
            from(c in ReadCursor,
              update: [
                set: [last_read_message_id: ^message_id, updated_at: ^DateTime.utc_now(:second)]
              ],
              # Null once the message it was on is deleted: anything is ahead.
              where:
                is_nil(c.last_read_message_id) or
                  fragment("EXCLUDED.last_read_message_id > ?", c.last_read_message_id)
            ),
          conflict_target: {:unsafe_fragment, "(user_id, chat_type, chat_ref_id)"},
          # `mark_read/4` writes only a mark ahead of the cursor it read, but
          # another tab's may have passed it since. That updates no row, which
          # Ecto reports as stale and raises on: here it is the forward-only
          # rule doing its job.
          allow_stale: true
        )
      end)

    with {:ok, written} <- moved do
      # Read back: a mark that lost to another tab's wrote nothing, and telling
      # the devices of it would move them behind the cursor.
      cursor = get_read_cursor(user_id, chat_type, chat_ref_id) || written

      if cursor.last_read_message_id == message_id,
        do: Gamend.Broadcast.publish("user:#{user_id}", {:chat_read, attrs})

      {:ok, cursor}
    end
  end

  defp validate_read_message(_user_id, _chat_type, _chat_ref_id, message_id)
       when not is_binary(message_id),
       do: {:error, :invalid_message}

  defp validate_read_message(user_id, ChatType.friend(), friend_id, message_id) do
    case Repo.get(Message, message_id) do
      %Message{chat_type: ChatType.friend(), sender_id: ^user_id, chat_ref_id: ^friend_id} ->
        :ok

      %Message{chat_type: ChatType.friend(), sender_id: ^friend_id, chat_ref_id: ^user_id} ->
        :ok

      nil ->
        {:error, :message_not_found}

      _message ->
        {:error, :message_not_in_chat}
    end
  end

  defp validate_read_message(_user_id, chat_type, chat_ref_id, message_id) do
    case Repo.get(Message, message_id) do
      %Message{chat_type: ^chat_type, chat_ref_id: ^chat_ref_id} -> :ok
      nil -> {:error, :message_not_found}
      _message -> {:error, :message_not_in_chat}
    end
  end

  @doc """
  Get the read cursor for a user in a chat conversation.

  Returns `nil` if the user has never opened this conversation.
  """
  @spec get_read_cursor(Ecto.UUID.t(), String.t(), Ecto.UUID.t()) :: ReadCursor.t() | nil
  def get_read_cursor(user_id, chat_type, chat_ref_id) do
    from(c in ReadCursor,
      where: c.user_id == ^user_id and c.chat_type == ^chat_type and c.chat_ref_id == ^chat_ref_id
    )
    |> Repo.one()
  end

  @doc """
  Count unread messages for a user in a specific chat conversation.

  Returns 0 if the user has read all messages or has no cursor (all are unread
  in which case `count_messages/2` should be used instead).
  """
  @spec count_unread(Ecto.UUID.t(), String.t(), Ecto.UUID.t()) :: non_neg_integer()
  def count_unread(user_id, chat_type, chat_ref_id) do
    case get_read_cursor(user_id, chat_type, chat_ref_id) do
      nil ->
        # Never read — all messages are unread
        count_messages(chat_type, chat_ref_id)

      %ReadCursor{last_read_message_id: nil} ->
        count_messages(chat_type, chat_ref_id)

      %ReadCursor{last_read_message_id: last_id} ->
        from(m in Message,
          where:
            m.chat_type == ^chat_type and m.chat_ref_id == ^chat_ref_id and
              m.id > ^last_id
        )
        |> Repo.aggregate(:count, :id)
    end
  end

  @doc """
  Count unread friend DMs between two users for a specific user.
  """
  @spec count_unread_friend(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def count_unread_friend(user_id, friend_id) do
    cursor = get_read_cursor(user_id, ChatType.friend(), friend_id)

    query =
      from(m in Message,
        where:
          m.chat_type == ^ChatType.friend() and m.sender_id == ^friend_id and
            m.chat_ref_id == ^user_id
      )

    case cursor do
      nil ->
        Repo.aggregate(query, :count, :id)

      %ReadCursor{last_read_message_id: nil} ->
        Repo.aggregate(query, :count, :id)

      %ReadCursor{last_read_message_id: last_id} ->
        from(m in query, where: m.id > ^last_id)
        |> Repo.aggregate(:count, :id)
    end
  end

  @doc """
  Count unread friend DMs for a user across all friends.

  Returns a map of `%{friend_id => unread_count}` for friends that have
  at least one unread message.
  """
  @spec count_unread_friends_batch(Ecto.UUID.t(), [Ecto.UUID.t()]) :: %{
          Ecto.UUID.t() => non_neg_integer()
        }
  def count_unread_friends_batch(_user_id, []), do: %{}

  def count_unread_friends_batch(user_id, friend_ids) do
    from(m in Message,
      left_join: c in ReadCursor,
      on:
        c.user_id == ^user_id and c.chat_type == ^ChatType.friend() and
          c.chat_ref_id == m.sender_id,
      where:
        m.chat_type == ^ChatType.friend() and m.sender_id in ^friend_ids and
          m.chat_ref_id == ^user_id,
      where: is_nil(c.last_read_message_id) or m.id > c.last_read_message_id,
      group_by: m.sender_id,
      select: {m.sender_id, count(m.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Count unread messages for a user in multiple group chats.

  Returns a map of `%{group_id => unread_count}`.
  """
  @spec count_unread_groups_batch(Ecto.UUID.t(), [Ecto.UUID.t()]) :: %{
          Ecto.UUID.t() => non_neg_integer()
        }
  def count_unread_groups_batch(_user_id, []), do: %{}

  def count_unread_groups_batch(user_id, group_ids) do
    from(m in Message,
      left_join: c in ReadCursor,
      on:
        c.user_id == ^user_id and c.chat_type == ^ChatType.group() and
          c.chat_ref_id == m.chat_ref_id,
      where: m.chat_type == ^ChatType.group() and m.chat_ref_id in ^group_ids,
      where: is_nil(c.last_read_message_id) or m.id > c.last_read_message_id,
      group_by: m.chat_ref_id,
      select: {m.chat_ref_id, count(m.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # ---------------------------------------------------------------------------
  # Delete helpers (for cleanup / admin)
  # ---------------------------------------------------------------------------

  @doc "Delete all messages for a given chat conversation."
  @spec delete_messages(String.t(), Ecto.UUID.t()) :: {non_neg_integer(), nil}
  def delete_messages(chat_type, chat_ref_id) do
    result =
      from(m in Message,
        where: m.chat_type == ^chat_type and m.chat_ref_id == ^chat_ref_id
      )
      |> Repo.in_lock_order(:update)
      |> Repo.delete_all()

    invalidate_chat_cache(chat_type, chat_ref_id)
    result
  end

  @doc "Delete all read cursors for a given chat conversation."
  @spec delete_read_cursors(String.t(), Ecto.UUID.t()) :: {non_neg_integer(), nil}
  def delete_read_cursors(chat_type, chat_ref_id) do
    from(c in ReadCursor,
      where: c.chat_type == ^chat_type and c.chat_ref_id == ^chat_ref_id
    )
    |> Repo.in_lock_order(:update)
    |> Repo.delete_all()
  end

  @doc "Delete all chat data (messages + read cursors) for a given conversation."
  @spec cleanup_chat(String.t(), Ecto.UUID.t()) :: :ok
  def cleanup_chat(chat_type, chat_ref_id) do
    delete_messages(chat_type, chat_ref_id)
    delete_read_cursors(chat_type, chat_ref_id)
    :ok
  end

  @doc """
  Delete all friend DM messages and read cursors between two users.

  Friend messages are stored bidirectionally (each user's messages use
  the other's id as chat_ref_id), so both directions must be cleaned up.
  """
  @spec cleanup_friend_chat(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def cleanup_friend_chat(user_a_id, user_b_id) do
    # Delete messages in both directions
    from(m in Message,
      where:
        (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_a_id and
           m.chat_ref_id == ^user_b_id) or
          (m.chat_type == ^ChatType.friend() and m.sender_id == ^user_b_id and
             m.chat_ref_id == ^user_a_id)
    )
    |> Repo.in_lock_order(:update)
    |> Repo.delete_all()

    # Delete read cursors for both users
    from(c in ReadCursor,
      where:
        (c.chat_type == ^ChatType.friend() and c.user_id == ^user_a_id and
           c.chat_ref_id == ^user_b_id) or
          (c.chat_type == ^ChatType.friend() and c.user_id == ^user_b_id and
             c.chat_ref_id == ^user_a_id)
    )
    |> Repo.in_lock_order(:update)
    |> Repo.delete_all()

    invalidate_chat_cache(ChatType.friend(), user_a_id)
    invalidate_chat_cache(ChatType.friend(), user_b_id)
    :ok
  end

  @doc "Get a single message by id."
  @spec get_message(Ecto.UUID.t()) :: Message.t() | nil
  @decorate cacheable(
              key: {:chat, :message, message_row_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_message(id) do
    Repo.get(Message, id)
  end

  # ---------------------------------------------------------------------------
  # Update / Delete own messages
  # ---------------------------------------------------------------------------

  # What an edit may change, in either key style.
  @editable_attrs ["content", "metadata", :content, :metadata]

  @doc """
  Update a chat message owned by the given user.

  Only the `content` and `metadata` fields can be changed. Returns
  `{:error, :not_found}` if the message does not exist or
  `{:error, :forbidden}` if the caller is not the sender.

  An edit is checked as a send is (`send_message/2`): a sender who may no
  longer write there (blocked by the friend, out of the group, lobby or
  party) gets that send's error (`:blocked`, `:not_friends`,
  `:not_in_group`, `:not_in_lobby`, `:not_in_party`), a muted sender gets
  `{:error, :muted}`, a blocked word `{:error, :blocked_content}`, a masked
  word is masked and a flagged one reported, then the `before_chat_message`
  hook may change or refuse it (`{:error, {:hook_rejected, reason}}`). The
  hook sees the edit with its conversation, as a send's: `chat_type`,
  `chat_ref_id`, and `message_id`, which only an edit carries. Only the
  `content` and `metadata` it answers are saved. Slow mode does not apply to
  an edit.
  """
  @spec update_message(Ecto.UUID.t(), Ecto.UUID.t(), map()) ::
          {:ok, Message.t()}
          | {:error,
             :not_found
             | :forbidden
             | :blocked
             | :not_friends
             | :not_in_group
             | :not_in_lobby
             | :not_in_party
             | :muted
             | :blocked_content
             | :user_not_found
             | {:hook_rejected, term()}
             | Ecto.Changeset.t()}
  def update_message(user_id, message_id, attrs) when is_map(attrs) do
    case Repo.get(Message, message_id) do
      nil ->
        {:error, :not_found}

      %Message{sender_id: ^user_id} = message ->
        where = %{"chat_type" => message.chat_type, "chat_ref_id" => message.chat_ref_id}

        with :ok <- validate_chat_access(user_id, where),
             :ok <- check_mute(user_id, where),
             {:ok, attrs, flagged} <- apply_word_filter(attrs, message.metadata),
             {:ok, attrs} <- run_before_hook(user_id, edit_context(attrs, message)) do
          do_update_message(message, Map.take(attrs, @editable_attrs), flagged)
        end

      %Message{} ->
        {:error, :forbidden}
    end
  end

  # The conversation the hook sees on a send, plus the message, in the
  # caller's key style: Ecto refuses a map of mixed keys.
  defp edit_context(attrs, message) do
    context = %{
      chat_type: message.chat_type,
      chat_ref_id: message.chat_ref_id,
      message_id: message.id
    }

    if Enum.any?(Map.keys(attrs), &is_atom/1),
      do: Map.merge(context, attrs),
      else:
        Map.merge(Map.new(context, fn {key, value} -> {Atom.to_string(key), value} end), attrs)
  end

  defp do_update_message(message, attrs, flagged) do
    case message |> Message.update_changeset(attrs) |> Repo.update() do
      {:ok, updated} ->
        updated = Repo.preload(updated, :sender)
        invalidate_chat_cache(updated.chat_type, updated.chat_ref_id)

        broadcast_chat(
          updated.chat_type,
          updated.chat_ref_id,
          updated.sender_id,
          {:chat_message_updated, updated}
        )

        if flagged != [] do
          Gamend.Async.run(fn -> Reports.report_flagged_message(updated, flagged) end)
        end

        {:ok, updated}

      {:error, _cs} = err ->
        err
    end
  end

  @doc """
  Delete a chat message owned by the given user.

  Returns `{:error, :not_found}` if the message does not exist or
  `{:error, :forbidden}` if the caller is not the sender.
  """
  @spec delete_own_message(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Message.t()} | {:error, :not_found | :forbidden | Ecto.Changeset.t()}
  def delete_own_message(user_id, message_id) do
    case Repo.get(Message, message_id) do
      nil ->
        {:error, :not_found}

      %Message{sender_id: ^user_id} = message ->
        case Repo.delete(message) do
          {:ok, deleted} ->
            invalidate_chat_cache(deleted.chat_type, deleted.chat_ref_id)

            broadcast_chat(
              deleted.chat_type,
              deleted.chat_ref_id,
              deleted.sender_id,
              {:chat_message_deleted, deleted}
            )

            {:ok, deleted}

          {:error, _cs} = err ->
            err
        end

      %Message{} ->
        {:error, :forbidden}
    end
  end

  # ---------------------------------------------------------------------------
  # Admin helpers
  # ---------------------------------------------------------------------------

  @doc "List all messages (admin). Supports filters: sender_id, chat_type, chat_ref_id, content."
  @spec list_all_messages(map(), keyword()) :: [Message.t()]
  def list_all_messages(filters \\ %{}, opts \\ []) do
    sort_by = Keyword.get(opts, :sort_by, nil)

    base_admin_query(filters)
    |> admin_sort(sort_by)
    |> Gamend.Query.page(opts)
    |> preload(:sender)
    |> Repo.all()
  end

  @doc "Count all messages matching filters (admin)."
  @spec count_all_messages(map()) :: non_neg_integer()
  def count_all_messages(filters \\ %{}) do
    base_admin_query(filters) |> Repo.aggregate(:count, :id)
  end

  @doc "Count distinct users who have sent at least one chat message."
  @spec count_unique_senders() :: non_neg_integer()
  def count_unique_senders do
    from(m in Message, select: count(m.sender_id, :distinct))
    |> Repo.one()
  end

  @doc ~S"""
  Count messages grouped by chat_type.

  Returns a map like `%{"lobby" => 10, "group" => 5, "friend" => 3}`.
  """
  @spec count_messages_by_type() :: map()
  def count_messages_by_type do
    from(m in Message, group_by: m.chat_type, select: {m.chat_type, count(m.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Admin: delete a single message by id."
  @spec admin_delete_message(Ecto.UUID.t()) ::
          {:ok, Message.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def admin_delete_message(id) do
    case Repo.get(Message, id) do
      nil ->
        {:error, :not_found}

      message ->
        result = Repo.delete(message)
        invalidate_chat_cache(message.chat_type, message.chat_ref_id)
        result
    end
  end

  defp base_admin_query(filters) do
    query = from(m in Message)

    query =
      case Map.get(filters, :sender_id) || Map.get(filters, "sender_id") do
        nil -> query
        "" -> query
        v -> where_id(query, :sender_id, v)
      end

    query =
      case Map.get(filters, :chat_type) || Map.get(filters, "chat_type") do
        nil -> query
        "" -> query
        v -> where(query, [m], m.chat_type == ^v)
      end

    query =
      case Map.get(filters, :chat_ref_id) || Map.get(filters, "chat_ref_id") do
        nil -> query
        "" -> query
        v -> where_id(query, :chat_ref_id, v)
      end

    query =
      case Map.get(filters, :content) || Map.get(filters, "content") do
        nil ->
          query

        "" ->
          query

        v ->
          pattern = "%#{Repo.escape_like(v)}%"
          where(query, [m], fragment("? LIKE ? ESCAPE '\\'", m.content, ^pattern))
      end

    query
  end

  # An admin filter typed by hand: an id that is not one matches nothing.
  defp where_id(query, field, value) do
    case Gamend.UUIDv7.cast_or_nil(to_string(value)) do
      nil -> where(query, [_], false)
      id -> where(query, [m], field(m, ^field) == ^id)
    end
  end

  defp admin_sort(query, SortKey.inserted_at_asc()), do: order_by(query, [m], asc: m.inserted_at)
  defp admin_sort(query, SortKey.inserted_at()), do: order_by(query, [m], desc: m.inserted_at)
  defp admin_sort(query, _), do: order_by(query, [m], desc: m.inserted_at)

  # ---------------------------------------------------------------------------
  # Moderation (see Gamend.Chat.Moderation and Gamend.Chat.Reports)
  # ---------------------------------------------------------------------------
  #
  # Re-exported here because `Gamend.Chat` is the module the plugin SDK is
  # generated from (`@sdk_modules` in `mix gen.sdk`) — a plugin can only call
  # what lives on the context.

  @doc """
  Mute `user_id` in `scope` (`"global"`, `"lobby"`, `"group"` or `"party"`).

  `scope_ref_id` is the room id, or `nil` for a global mute. `attrs` may carry
  `expires_at` (nil means permanent), `reason`, `muted_by` and `source`
  (`:plugin` by default). A mute is a chat ban (`Gamend.Bans`, kind `:chat`):
  it is kept as history when it ends, and fires `after_ban_created` and
  `after_ban_lifted`. The `before_ban_create/1` hook may refuse it:
  `{:error, {:hook_rejected, reason}}`.
  """
  @spec mute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, map()) ::
          {:ok, Gamend.Bans.Ban.t()}
          | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  defdelegate mute_user(user_id, scope, scope_ref_id, attrs \\ %{}), to: Moderation

  @doc """
  Lift a mute; `by` is who lifted it. Returns `{:ok, count}` — 0 when the user
  was not muted, or `{:error, {:hook_rejected, reason}}` when the
  `before_ban_lift/1` hook refuses.
  """
  @spec unmute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, Ecto.UUID.t() | nil) ::
          {:ok, non_neg_integer()} | {:error, {:hook_rejected, term()}}
  defdelegate unmute_user(user_id, scope, scope_ref_id \\ nil, by \\ nil), to: Moderation

  @doc "Whether `user_id` is currently muted for the given chat."
  @spec muted?(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil) :: boolean()
  defdelegate muted?(user_id, chat_type, chat_ref_id), to: Moderation

  @doc "List mutes. Filters: `:user_id`, `:scope`, `:scope_ref_id`, `:active`."
  @spec list_mutes(map(), keyword()) :: [Gamend.Bans.Ban.t()]
  defdelegate list_mutes(filters \\ %{}, opts \\ []), to: Moderation

  @doc "Count mutes matching `filters`."
  @spec count_mutes(map()) :: non_neg_integer()
  defdelegate count_mutes(filters \\ %{}), to: Moderation

  @doc "File a report about a message on behalf of `reporter_id`."
  @spec report_message(Ecto.UUID.t(), Ecto.UUID.t(), String.t() | nil) ::
          {:ok, Gamend.Chat.Report.t()} | {:error, term()}
  defdelegate report_message(reporter_id, message_id, reason \\ nil), to: Reports

  @doc "List reports. Filters: `:status`, `:reported_user_id`, `:reporter_id`."
  @spec list_reports(map(), keyword()) :: [Gamend.Chat.Report.t()]
  defdelegate list_reports(filters \\ %{}, opts \\ []), to: Reports

  @doc "Count reports matching `filters`."
  @spec count_reports(map()) :: non_neg_integer()
  defdelegate count_reports(filters \\ %{}), to: Reports

  @doc "Claim a report for review, moving it from open to reviewing."
  @spec review_report(Gamend.Chat.Report.t() | Ecto.UUID.t()) ::
          {:ok, Gamend.Chat.Report.t()} | {:error, term()}
  defdelegate review_report(report), to: Reports

  @doc "Resolve a report: set its status, with an optional note and resolver."
  @spec resolve_report(Gamend.Chat.Report.t() | Ecto.UUID.t(), String.t(), map()) ::
          {:ok, Gamend.Chat.Report.t()}
          | {:error, :not_found | :status_changed | Ecto.Changeset.t()}
  defdelegate resolve_report(report, status, attrs \\ %{}), to: Reports

  @doc """
  Every blocklist entry matching `content`, as `[{word, severity, match_mode}]`.
  """
  @spec filter_hits(String.t()) :: [{String.t(), String.t(), String.t()}]
  defdelegate filter_hits(content), to: Moderation, as: :hits
end
