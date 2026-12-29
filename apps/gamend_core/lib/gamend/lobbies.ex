defmodule Gamend.Lobbies do
  @moduledoc """
  Context module for lobby management: creating, updating, listing and searching lobbies.

  This module contains the core domain operations; more advanced membership and
  permission logic will be added in follow-up tasks.

  ## Usage

      # Create a lobby (returns {:ok, lobby} | {:error, changeset})
      {:ok, lobby} = Gamend.Lobbies.create_lobby(%{name: "fun-room", title: "Fun Room", host_id: host_id})

      # List public lobbies (paginated/filterable)
      lobbies = Gamend.Lobbies.list_lobbies(%{}, page: 1, page_size: 25)

      # Join and leave
      {:ok, user} = Gamend.Lobbies.join_lobby(user, lobby.id)
      {:ok, _} = Gamend.Lobbies.leave_lobby(user)

      # Get current lobby members
      members = Gamend.Lobbies.get_lobby_members(lobby)

      # Subscribe to global or per-lobby events
      :ok = Gamend.Lobbies.subscribe_lobbies()
      :ok = Gamend.Lobbies.subscribe_lobby(lobby.id)

  ## PubSub Events

  This module broadcasts the following events:

  - `"lobbies"` topic (global lobby list changes). Each event says whether the
    lobby is hidden, so a subscriber showing the public list drops it without a
    lookup:
    - `{:lobby_created, lobby}` - a new lobby was created (`lobby.is_hidden`)
    - `{:lobby_updated, lobby, was_hidden?}` - a lobby was updated; `lobby` is
      the row after the write and `was_hidden?` the visibility before it, so a
      lobby going hidden or visible is told apart from an ordinary update
    - `{:lobby_deleted, lobby_id, hidden?}` - a lobby was deleted
    - `{:lobby_membership_changed, lobby_id, hidden?}` - a lobby's members changed

  - `"lobby:<lobby_id>"` topic (per-lobby membership changes):
    - `{:user_joined, lobby_id, user_id}` - a user joined the lobby
    - `{:user_left, lobby_id, user_id}` - a user left the lobby
    - `{:user_kicked, lobby_id, user_id}` - a user was kicked from the lobby
    - `{:lobby_updated, lobby}` - the lobby settings were updated
    - `{:host_changed, lobby_id, new_host_id}` - the host changed (e.g., after host leaves)
  """

  import Ecto.Query, warn: false
  use Nebulex.Caching, cache: Gamend.Cache

  require Gamend.Placeholder, as: Placeholder
  require Logger

  alias Bcrypt
  alias Gamend.Accounts
  alias Gamend.Accounts.PasswordHash
  alias Gamend.Accounts.User
  alias Gamend.AfterCommit
  alias Gamend.Friends
  alias Gamend.KV
  alias Gamend.Lobbies.Lobby
  alias Gamend.Lobbies.SpectatorTracker
  alias Gamend.Lobbies.States
  alias Gamend.Lock
  alias Gamend.Lock.Local
  alias Gamend.Repo
  alias Gamend.Repo.AdvisoryLock
  alias Gamend.Types

  require Gamend.Chat.ChatType, as: ChatType
  require Gamend.Notifications.NotificationType, as: NotificationType
  require Gamend.SortKey, as: SortKey

  @unknown Placeholder.unknown()

  # A state is a game-chosen word (see Gamend.Lobbies.States); core only
  # keeps it a sane string, since a host can set it over the API.
  @max_state_length 64

  defp invalidate_accounts_user_cache(user_id) when is_binary(user_id) do
    # Synchronous invalidation including index keys — the client may join a
    # channel immediately after a lobby operation, so the cached user must
    # already be cleared.
    Gamend.Accounts.invalidate_user_cache_by_id(user_id)
  end

  # PubSub topic names
  @lobbies_topic "lobbies"

  defp lobby_cache_version(lobby_id) when is_binary(lobby_id) do
    Gamend.Cache.get!({:lobbies, :lobby_version, lobby_id}) || 1
  end

  defp invalidate_lobby_cache(lobby_id) when is_binary(lobby_id) do
    Gamend.Async.run(fn ->
      _ = Gamend.Cache.bump_version({:lobbies, :lobby_version, lobby_id})
      :ok
    end)

    :ok
  end

  defp cache_match(nil), do: false
  defp cache_match(_), do: true

  @doc """
  Subscribe to global lobby events (lobby created, updated, deleted).
  """
  @spec subscribe_lobbies() :: :ok | {:error, term()}
  def subscribe_lobbies do
    Phoenix.PubSub.subscribe(Gamend.PubSub, @lobbies_topic)
  end

  @doc """
  Subscribe to a specific lobby's events (membership changes, updates).
  """
  @spec subscribe_lobby(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_lobby(lobby_id) do
    Phoenix.PubSub.subscribe(Gamend.PubSub, "lobby:#{lobby_id}")
  end

  @doc """
  Unsubscribe from a specific lobby's events.
  """
  @spec unsubscribe_lobby(Ecto.UUID.t()) :: :ok
  def unsubscribe_lobby(lobby_id) do
    Phoenix.PubSub.unsubscribe(Gamend.PubSub, "lobby:#{lobby_id}")
  end

  defp broadcast_lobbies(event) do
    Gamend.Broadcast.publish(@lobbies_topic, load_host(event))
  end

  # Every subscriber to the global list serializes the lobby independently, so
  # anything the serializer has to look up is looked up once per subscriber: an
  # unloaded `:host` sends each of them to `Accounts.get_user/1` for the host's
  # display name. One lobby_created with a lobby-browser screen open on 1000
  # clients was 1000 user reads. Resolve it once here, from the same cache
  # those reads would have hit.
  defp load_host({tag, %Lobby{} = lobby}), do: {tag, with_host(lobby)}
  defp load_host({tag, %Lobby{} = lobby, was_hidden?}), do: {tag, with_host(lobby), was_hidden?}
  defp load_host(event), do: event

  defp with_host(%Lobby{host: %Ecto.Association.NotLoaded{}, host_id: host_id} = lobby)
       when is_binary(host_id) do
    case Accounts.get_user(host_id) do
      %User{} = host -> %{lobby | host: host}
      _ -> lobby
    end
  end

  defp with_host(lobby), do: lobby

  # A lobby gone before the event is read (`nil`) counts as hidden: there is
  # nothing left for the public list to show.
  defp broadcast_membership_changed(lobby_id, lobby) do
    hidden? = match?(%Lobby{is_hidden: true}, lobby) or is_nil(lobby)
    broadcast_lobbies({:lobby_membership_changed, lobby_id, hidden?})
  end

  defp broadcast_lobby(lobby_id, event) do
    Gamend.Broadcast.publish("lobby:#{lobby_id}", event)
  end

  @doc "Broadcast a member presence event (online/offline) to a lobby's PubSub topic."
  @spec broadcast_member_presence(Ecto.UUID.t(), tuple()) :: :ok | {:error, term()}
  def broadcast_member_presence(lobby_id, event) do
    broadcast_lobby(lobby_id, event)
  end

  @doc """
  List lobbies. Accepts optional search filters.

  ## Filters

    * `:title` - Filter by title (partial match)
    * `:is_passworded` - boolean or string 'true'/'false' (omit for any)
    * `:is_locked` - boolean or string 'true'/'false' (omit for any)
    * `:state` - lifecycle state (see `Gamend.Lobbies.States`)
    * `:min_users` - Filter lobbies with max_users >= value
    * `:max_users` - Filter lobbies with max_users <= value
    * `:metadata_key` - Filter by metadata key
    * `:metadata_value` - Filter by metadata value (requires metadata_key)

  ## Options

  See `t:Gamend.Types.lobby_list_opts/0` for available options.
  """
  @spec list_lobbies() :: [Lobby.t()]
  @spec list_lobbies(map()) :: [Lobby.t()]
  @spec list_lobbies(map(), Types.lobby_list_opts()) :: [Lobby.t()]
  def list_lobbies(filters \\ %{}, opts \\ []) do
    list_lobbies_uncached(filters, opts)
  end

  defp list_lobbies_uncached(filters, opts) do
    q = from(l in Lobby)

    q =
      q
      |> filter_by_title(filters)
      |> filter_by_hidden_false()
      |> filter_by_passworded(filters)
      |> filter_by_locked(filters)
      |> filter_by_state(filters)
      |> filter_by_min_users(filters)
      |> filter_by_max_users(filters)

    results = q |> preload(:host) |> paginate(opts)

    filter_by_metadata_in_memory(results, filters)
  end

  defp filter_by_hidden_false(q) do
    from l in q, where: l.is_hidden == false
  end

  defp filter_by_state(q, filters) do
    case Map.get(filters, :state) || Map.get(filters, "state") do
      nil -> q
      v when is_binary(v) and v != "" -> from l in q, where: l.state == ^v
      _ -> q
    end
  end

  defp filter_by_passworded(q, filters) do
    case Map.get(filters, :is_passworded) || Map.get(filters, "is_passworded") do
      nil -> q
      v when v in [true, "true", "1"] -> from l in q, where: not is_nil(l.password_hash)
      v when v in [false, "false", "0"] -> from l in q, where: is_nil(l.password_hash)
      _ -> q
    end
  end

  defp filter_by_min_users(q, filters) do
    case Map.get(filters, :min_users) || Map.get(filters, "min_users") do
      nil ->
        q

      v ->
        case to_int_or_nil(v) do
          nil -> q
          int -> from l in q, where: l.max_users >= ^int
        end
    end
  end

  defp filter_by_max_users(q, filters) do
    case Map.get(filters, :max_users) || Map.get(filters, "max_users") do
      nil ->
        q

      v ->
        case to_int_or_nil(v) do
          nil -> q
          int -> from l in q, where: l.max_users <= ^int
        end
    end
  end

  defp filter_by_metadata_in_memory(results, filters) do
    case Map.get(filters, :metadata_key) || Map.get(filters, "metadata_key") do
      nil ->
        results

      key ->
        value = Map.get(filters, :metadata_value) || Map.get(filters, "metadata_value")

        Enum.filter(results, fn l ->
          case Map.get(l.metadata || %{}, key) do
            nil -> false
            _ when is_nil(value) -> true
            v -> String.contains?(to_string(v), to_string(value))
          end
        end)
    end
  end

  @doc "Count lobbies matching filters (excludes hidden ones unless admin list used). If metadata filters are supplied, they will be applied after fetching."
  @spec count_list_lobbies() :: non_neg_integer()
  @spec count_list_lobbies(map()) :: non_neg_integer()
  def count_list_lobbies(filters \\ %{}) do
    count_list_lobbies_uncached(filters)
  end

  defp count_list_lobbies_uncached(filters) do
    q =
      from(l in Lobby)
      |> filter_by_title(filters)
      |> filter_by_hidden_false()

    db_count = Repo.one(from l in q, select: count(l.id)) || 0

    metadata_key = Map.get(filters, :metadata_key) || Map.get(filters, "metadata_key")
    metadata_value = Map.get(filters, :metadata_value) || Map.get(filters, "metadata_value")

    if is_nil(metadata_key) do
      db_count
    else
      q
      |> Repo.all()
      |> Enum.count(fn l ->
        case Map.get(l.metadata || %{}, metadata_key) do
          nil -> false
          _ when is_nil(metadata_value) -> true
          v -> String.contains?(to_string(v), to_string(metadata_value))
        end
      end)
    end
  end

  @doc """
  List ALL lobbies including hidden ones. For admin use only.
  Accepts filters: %{
    title: string,
    is_hidden: boolean/string,
    is_locked: boolean/string,
    has_password: boolean/string,
    min_users: integer (filter by max_users >= val),
    max_users: integer (filter by max_users <= val)
  }
  """
  @spec list_all_lobbies() :: [Lobby.t()]
  @spec list_all_lobbies(map()) :: [Lobby.t()]
  @spec list_all_lobbies(map(), Types.pagination_opts()) :: [Lobby.t()]
  def list_all_lobbies(filters \\ %{}, opts \\ []) do
    page = Keyword.get(opts, :page, nil)
    page_size = Keyword.get(opts, :page_size, nil)

    if page && page_size do
      list_all_lobbies_paged_uncached(filters, page, page_size)
    else
      q = from(l in Lobby)
      q = apply_admin_filters(q, filters)
      Repo.all(q)
    end
  end

  defp list_all_lobbies_paged_uncached(filters, page, page_size)
       when is_map(filters) and is_integer(page) and is_integer(page_size) do
    q = from(l in Lobby)
    q = apply_admin_filters(q, filters)
    sort_by = Map.get(filters, "sort_by") || Map.get(filters, :sort_by) || SortKey.updated_at()
    q = apply_admin_sort(q, sort_by)

    offset = (page - 1) * page_size
    Repo.all(from l in q, limit: ^page_size, offset: ^offset)
  end

  @doc """
  Count ALL lobbies matching filters. For admin pagination.
  """
  @spec count_list_all_lobbies() :: non_neg_integer()
  @spec count_list_all_lobbies(map()) :: non_neg_integer()
  def count_list_all_lobbies(filters \\ %{}) do
    count_list_all_lobbies_uncached(filters)
  end

  defp count_list_all_lobbies_uncached(filters) when is_map(filters) do
    q = from(l in Lobby)
    q = apply_admin_filters(q, filters)
    Repo.aggregate(q, :count, :id)
  end

  @doc """
  Aggregate lobby counts for the public stats endpoint.

  Spectators live in Presence, keyed per lobby topic, and Presence cannot
  enumerate its own topics — so the lobby ids come from the table first. That
  makes the total one query plus an ETS read per lobby, which is why it sits
  inside the cached snapshot rather than being computed per request.
  """
  @spec stats() :: %{
          lobbies_total: non_neg_integer(),
          by_state: %{String.t() => non_neg_integer()},
          spectators: non_neg_integer()
        }
  def stats do
    Gamend.Cache.cached({:lobbies, :stats}, [ttl: Gamend.Cache.ttl()], fn ->
      lobby_ids = Repo.all(from(l in Lobby, select: l.id))

      spectators =
        lobby_ids
        |> SpectatorTracker.counts()
        |> Map.values()
        |> Enum.sum()

      %{
        lobbies_total: length(lobby_ids),
        by_state: lobby_counts_by_state(),
        spectators: spectators
      }
    end)
  end

  @doc "Ids of lobbies with WebRTC enabled — the signaling rooms that can exist."
  @spec webrtc_enabled_lobby_ids() :: [Ecto.UUID.t()]
  def webrtc_enabled_lobby_ids do
    Repo.all(from(l in Lobby, where: l.webrtc_enabled == true, select: l.id))
  end

  # One grouped query rather than a count per state: states are game-chosen
  # words, so the set is not known here.
  defp lobby_counts_by_state do
    from(l in Lobby, group_by: l.state, select: {l.state, count(l.id)})
    |> Repo.all()
    |> Map.new(fn {state, count} -> {state || @unknown, count} end)
  end

  @doc """
  Returns the count of hostless lobbies.
  """
  @spec count_hostless_lobbies() :: non_neg_integer()
  def count_hostless_lobbies do
    Repo.one(from l in Lobby, where: l.hostless == true, select: count(l.id)) || 0
  end

  @doc """
  Returns the count of hidden lobbies.
  """
  @spec count_hidden_lobbies() :: non_neg_integer()
  def count_hidden_lobbies do
    Repo.one(from l in Lobby, where: l.is_hidden == true, select: count(l.id)) || 0
  end

  @doc """
  Returns the count of locked lobbies.
  """
  @spec count_locked_lobbies() :: non_neg_integer()
  def count_locked_lobbies do
    Repo.one(from l in Lobby, where: l.is_locked == true, select: count(l.id)) || 0
  end

  @doc """
  Returns the count of lobbies with passwords.
  """
  @spec count_passworded_lobbies() :: non_neg_integer()
  def count_passworded_lobbies do
    Repo.one(from l in Lobby, where: not is_nil(l.password_hash), select: count(l.id)) || 0
  end

  defp apply_admin_filters(q, filters) do
    q
    |> filter_by_title(filters)
    |> filter_by_hidden(filters)
    |> filter_by_locked(filters)
    |> filter_by_state(filters)
    |> filter_by_password(filters)
    |> filter_by_min_users_admin(filters)
    |> filter_by_max_users_admin(filters)
  end

  defp filter_by_title(q, filters) do
    case Map.get(filters, :title) || Map.get(filters, "title") do
      nil ->
        q

      "" ->
        q

      term ->
        trimmed = term |> to_string() |> String.trim()

        if trimmed == "" do
          q
        else
          prefix = Repo.escape_like(String.downcase(trimmed)) <> "%"
          from l in q, where: fragment("lower(?) LIKE ? ESCAPE '\\'", l.title, ^prefix)
        end
    end
  end

  defp filter_by_hidden(q, filters) do
    case Map.get(filters, :is_hidden) || Map.get(filters, "is_hidden") do
      nil -> q
      "" -> q
      val when val in [true, "true", "1"] -> from l in q, where: l.is_hidden == true
      val when val in [false, "false", "0"] -> from l in q, where: l.is_hidden == false
      _ -> q
    end
  end

  defp filter_by_locked(q, filters) do
    case Map.get(filters, :is_locked) || Map.get(filters, "is_locked") do
      nil -> q
      "" -> q
      val when val in [true, "true", "1"] -> from l in q, where: l.is_locked == true
      val when val in [false, "false", "0"] -> from l in q, where: l.is_locked == false
      _ -> q
    end
  end

  defp filter_by_password(q, filters) do
    case Map.get(filters, :has_password) || Map.get(filters, "has_password") do
      nil -> q
      "" -> q
      val when val in [true, "true", "1"] -> from l in q, where: not is_nil(l.password_hash)
      val when val in [false, "false", "0"] -> from l in q, where: is_nil(l.password_hash)
      _ -> q
    end
  end

  defp filter_by_min_users_admin(q, filters) do
    case Map.get(filters, :min_users) || Map.get(filters, "min_users") do
      nil ->
        q

      "" ->
        q

      val ->
        val_int = to_int_or_nil(val) || 0
        from l in q, where: l.max_users >= ^val_int
    end
  end

  defp filter_by_max_users_admin(q, filters) do
    case Map.get(filters, :max_users) || Map.get(filters, "max_users") do
      nil ->
        q

      "" ->
        q

      val ->
        val_int = to_int_or_nil(val) || 0
        from l in q, where: l.max_users <= ^val_int
    end
  end

  defp apply_admin_sort(q, SortKey.updated_at()), do: order_by(q, [l], desc: l.updated_at)
  defp apply_admin_sort(q, SortKey.updated_at_asc()), do: order_by(q, [l], asc: l.updated_at)
  defp apply_admin_sort(q, SortKey.inserted_at()), do: order_by(q, [l], desc: l.inserted_at)
  defp apply_admin_sort(q, SortKey.inserted_at_asc()), do: order_by(q, [l], asc: l.inserted_at)
  defp apply_admin_sort(q, SortKey.max_users()), do: order_by(q, [l], desc: l.max_users)
  defp apply_admin_sort(q, SortKey.max_users_asc()), do: order_by(q, [l], asc: l.max_users)
  defp apply_admin_sort(q, _), do: order_by(q, [l], desc: l.updated_at)

  @doc """
  List lobbies visible to a specific user.
  Includes the user's own lobby even if it's hidden.
  """
  @spec list_lobbies_for_user(User.t() | nil) :: [Lobby.t()]
  @spec list_lobbies_for_user(User.t() | nil, map()) :: [Lobby.t()]
  @spec list_lobbies_for_user(User.t() | nil, map(), Types.lobby_list_opts()) :: [Lobby.t()]
  def list_lobbies_for_user(user, filters \\ %{}, opts \\ [])

  def list_lobbies_for_user(%User{id: user_id, lobby_id: user_lobby_id}, filters, opts) do
    public_lobbies = list_lobbies(filters, opts)

    if is_nil(user_lobby_id) do
      public_lobbies
    else
      # Check if user's lobby is hidden and needs to be included
      user_lobby = get_lobby(user_lobby_id)

      if is_nil(user_lobby) do
        _ = invalidate_accounts_user_cache(user_id)
        public_lobbies
      else
        if user_lobby.is_hidden &&
             !Enum.any?(public_lobbies, &(&1.id == user_lobby_id)) do
          [user_lobby | public_lobbies]
        else
          public_lobbies
        end
      end
    end
  end

  def list_lobbies_for_user(nil, filters, opts), do: list_lobbies(filters, opts)

  @doc """
  Join a user to a lobby.

  ## Options

    * `:password` - password for a password-protected lobby
    * `:bypass_lock` - when `true`, join succeeds even if the lobby is locked.
    * `:bypass_hidden` - when `true`, join succeeds even if the lobby is hidden.
      For server-side callers (matchmaking, hooks, admin) that already know the
      lobby is the right one; a client-facing path must never set it.
      Only set this from trusted server-side code; the HTTP and channel
      surfaces never pass it, so players cannot unlock a lobby themselves.

  Returns `{:ok, user}` with the updated user, or `{:error, reason}` where
  reason is one of `:already_in_lobby`, `:locked`, `:full`, `:blocked`,
  `:password_required`, `:invalid_password`, `:invalid_lobby`.
  """
  @spec join_lobby(User.t(), Lobby.t() | Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, term()}
  @spec join_lobby(User.t(), Lobby.t() | Ecto.UUID.t(), map() | keyword()) ::
          {:ok, User.t()} | {:error, term()}
  def join_lobby(user, lobby_arg, opts \\ %{})

  def join_lobby(%User{id: user_id} = _user, %Lobby{} = lobby, opts) do
    if is_nil(lobby.id) do
      Logger.error(
        "join_lobby called with lobby missing id user_id=#{user_id} title=#{inspect(lobby.title)}"
      )

      {:error, :invalid_lobby}
    else
      do_join(user_id, lobby, opts)
    end
  end

  def join_lobby(%User{} = user, lobby_id, opts) when is_binary(lobby_id) do
    case get_lobby(lobby_id) do
      %Lobby{} = lobby ->
        join_lobby(user, lobby, opts)

      nil ->
        {:error, :invalid_lobby}
    end
  end

  def join_lobby(_user, _lobby, _opts), do: {:error, :invalid}

  @doc """
  Moves a solo player from a named source lobby into a different lobby.

  The old seat survives a refused join. Server callers may pass the same
  bypass options as `join_lobby/3` and `alone_only: true` for matchmaking.
  """
  @spec move_lobby(User.t(), Ecto.UUID.t(), Lobby.t(), map() | keyword()) ::
          {:ok, User.t()} | {:error, term()}
  def move_lobby(%User{id: user_id}, source_id, %Lobby{} = target, opts \\ %{}) do
    with %Lobby{} = source <- Repo.get_uuid(Lobby, source_id),
         :ok <- different_lobbies(source.id, target.id),
         {:ok, user} <- movable_user(user_id, source.id),
         :ok <- check_move_destination(target, user, opts),
         :ok <- check_move_source(source.id, user.id, opts),
         :ok <- run_before_join(user, target, opts),
         :ok <- check_password(target, opt(opts, :password)) do
      move_seat(source, target, user, opts)
    else
      nil -> {:error, :not_in_lobby}
      {:error, reason} -> {:error, reason}
    end
  end

  defp different_lobbies(id, id), do: {:error, :already_in_lobby}
  defp different_lobbies(_, _), do: :ok

  defp movable_user(user_id, source_id) do
    case Repo.get(User, user_id) do
      %User{lobby_id: ^source_id, party_id: nil} = user -> {:ok, user}
      %User{lobby_id: ^source_id} -> {:error, :in_party}
      _ -> {:error, :not_in_lobby}
    end
  end

  defp check_move_destination(target, user, opts) do
    cond do
      target.is_hidden and not opt(opts, :bypass_hidden, false) -> {:error, :not_found}
      target.is_locked and not opt(opts, :bypass_lock, false) -> {:error, :locked}
      true -> check_seat(target, user.id)
    end
  end

  defp move_seat(source, target, user, opts) do
    # Opposite-direction moves must take the same two locks in the same order.
    [first, second] = Enum.sort([source.id, target.id])

    Lock.serialize(:lobby, first, [give_way: true], fn ->
      {:ok, result} =
        Lock.serialize(:lobby, second, fn ->
          write_lobby_move(source, target, user, opts)
        end)

      case result do
        {:ok, moved} -> moved
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp write_lobby_move(source, target, user, opts) do
    target_row = from l in Lobby, where: l.id == ^target.id

    with %Lobby{} = current <- Repo.one(Repo.lock_rows(target_row, :no_key_update)),
         :ok <- check_move_destination(current, user, opts),
         :ok <- same_lobby_password(current, target),
         :ok <- check_move_source(source.id, user.id, opts),
         {:ok, moved} <- swap_lobby_seat(user.id, source.id, current.id) do
      leave = handle_host_transfer(Repo.get(Lobby, source.id), user.id, user.id)
      _ = Gamend.ReadyChecks.remove_member(source.id, user.id)
      _ = Gamend.ReadyChecks.add_member(current.id, user.id)

      AfterCommit.defer(fn ->
        run_before_lobby_leave(user.id, source)
        clear_lobby_scoped_kv(user.id, source.id)
        broadcast_leave_result({:ok, leave}, source, user.id)
        maybe_run_after_lobby_leave({:ok, leave}, user.id, source)
        announce_join(moved, current, current.id)
      end)

      {:ok, moved}
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp same_lobby_password(%Lobby{password_hash: hash}, %Lobby{password_hash: hash}), do: :ok
  defp same_lobby_password(_, _), do: {:error, :state_changed}

  defp check_move_source(source_id, user_id, opts) do
    others = from u in User, where: u.lobby_id == ^source_id and u.id != ^user_id

    if opt(opts, :alone_only, false) and Repo.exists?(others),
      do: {:error, :already_in_lobby},
      else: :ok
  end

  defp swap_lobby_seat(user_id, source_id, target_id) do
    query =
      from u in User, where: u.id == ^user_id and u.lobby_id == ^source_id and is_nil(u.party_id)

    case Repo.compare_and_set(query,
           set: [
             lobby_id: target_id,
             lobby_joined_at: DateTime.utc_now(),
             updated_at: DateTime.utc_now(:second)
           ]
         ) do
      {:ok, user} -> {:ok, user}
      {:error, :precondition_failed} -> {:error, :state_changed}
    end
  end

  defp do_join(user_id, lobby, opts) do
    # Use Repo.get directly instead of cached Accounts.get_user/1.
    # The cached version would store the current lobby_id state which,
    # combined with concurrent requests through the Guardian pipeline,
    # can poison the cache via the non-atomic @decorate cacheable
    # (a concurrent Cache.put of stale data can land after the
    # post-commit Cache.delete inside create_membership).
    user = Repo.get(User, user_id)

    cond do
      user && user.lobby_id ->
        {:error, :already_in_lobby}

      lobby.is_locked and not opt(opts, :bypass_lock, false) ->
        {:error, :locked}

      # A hidden lobby is invite-only by construction: `list_lobbies/2` excludes
      # it and `show/2` 404s it "so a 403 does not confirm it exists" — but join
      # never checked, so an id (which the public user listing hands out via
      # `lobby_id`) was enough to walk into one. Server-side callers pass
      # `bypass_hidden` the way they already pass `bypass_lock`.
      lobby.is_hidden and not opt(opts, :bypass_hidden, false) ->
        {:error, :not_found}

      true ->
        case do_join_with_lock(user, lobby, opts, user_id) do
          {:ok, updated_user} ->
            # Post-commit: write the correct value to cache so stale
            # concurrent @decorate cacheable puts are overwritten.
            Accounts.cache_user(updated_user)
            {:ok, updated_user}

          error ->
            error
        end
    end
  end

  # The lock guards the seat count against a concurrent join, and only that.
  # The slow gates run before it: the plugin's hook (up to its timeout) and the
  # password check. Inside the lock they would hold the lobby and, on SQLite,
  # the only database connection, so repeated wrong passwords from one player
  # would stall every request in the server. The seat check also runs
  # first, unlocked, so a full lobby is refused without calling the hook.
  defp do_join_with_lock(user, lobby, opts, user_id) do
    with :ok <- check_seat(lobby, user_id),
         :ok <- run_before_join(user, lobby, opts),
         :ok <- check_password(lobby, opt(opts, :password)) do
      # The lock covers the lobby's seats; `create_membership/1` guards the
      # player's own row, which a join to another lobby does not wait on.
      Lock.serialize(:lobby, lobby.id, fn ->
        with :ok <- check_seat(lobby, user_id),
             {:ok, updated_user} <-
               create_membership(%{lobby_id: lobby.id, user_id: user_id}) do
          # In the seat's transaction, so the lobby's open ready check cannot
          # pass between the seat and the joiner's place on the board. Its
          # broadcast waits for the commit.
          _ = Gamend.ReadyChecks.add_member(lobby.id, user_id)
          updated_user
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  defp check_seat(lobby, user_id) do
    member_ids =
      Repo.all(
        from(u in User,
          where: u.lobby_id == ^lobby.id,
          select: u.id
        )
      )

    cond do
      length(member_ids) >= lobby.max_users -> {:error, :full}
      # A block in either direction keeps the pair apart, so the blocker does
      # not have to be the one already seated.
      Friends.any_blocked?(user_id, member_ids) -> {:error, :blocked}
      true -> :ok
    end
  end

  defp run_before_join(user, lobby, opts) do
    case Gamend.Hooks.internal_call(:before_lobby_join, [user, lobby, opts]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  # join opts accept either a map or a keyword list
  defp opt(opts, key, default \\ nil)
  defp opt(opts, key, default) when is_list(opts), do: Keyword.get(opts, key, default)
  defp opt(opts, key, default) when is_map(opts), do: Map.get(opts, key, default)

  defp check_password(%Lobby{password_hash: nil}, _password), do: :ok
  defp check_password(%Lobby{}, nil), do: {:error, :password_required}

  defp check_password(%Lobby{password_hash: hash}, password) do
    if PasswordHash.verify(password, hash), do: :ok, else: {:error, :invalid_password}
  end

  @spec get_lobby!(Ecto.UUID.t()) :: Lobby.t()
  @decorate cacheable(
              key: {:lobbies, :get, lobby_cache_version(id), id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_lobby!(id), do: Repo.get_uuid!(Lobby, id)

  @spec get_lobby(Ecto.UUID.t()) :: Lobby.t() | nil
  @decorate cacheable(
              key: {:lobbies, :get, lobby_cache_version(id), id},
              match: &cache_match/1,
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_lobby(id), do: Repo.get_uuid(Lobby, id)

  @doc """
  Gets all users currently in a lobby.

  Returns a list of User structs.

  ## Examples

      iex> get_lobby_members(lobby)
      [%User{}, %User{}]

      iex> get_lobby_members(lobby_id)
      [%User{}]

  """
  @spec get_lobby_members(Lobby.t() | Ecto.UUID.t()) :: [User.t()]
  def get_lobby_members(%Lobby{id: lobby_id}), do: get_lobby_members(lobby_id)

  def get_lobby_members(lobby_id) when is_binary(lobby_id) do
    Repo.all(
      from u in Gamend.Accounts.User,
        where: u.lobby_id == ^lobby_id,
        order_by: [asc: u.inserted_at]
    )
  end

  @doc """
  Creates a new lobby.

  ## Attributes

  See `t:Gamend.Types.lobby_create_attrs/0` for available fields.
  """
  @spec create_lobby() :: {:ok, Lobby.t()} | {:error, Ecto.Changeset.t() | term()}
  @spec create_lobby(Types.lobby_create_attrs()) ::
          {:ok, Lobby.t()} | {:error, Ecto.Changeset.t() | term()}
  def create_lobby(attrs \\ %{}) do
    with {:ok, attrs} <- prepare_lobby_create(attrs) do
      AfterCommit.transact(fn ->
        with {:ok, {lobby, host}} <- insert_lobby(attrs) do
          announce_lobby_created(lobby, host)
          {:ok, lobby}
        end
      end)
    end
  end

  defp prepare_lobby_create(attrs) do
    with {:ok, attrs} <- attrs |> normalize_changeset_params() |> hash_password() do
      prepare_lobby_create_attrs(attrs)
    end
  end

  defp prepare_lobby_create_attrs(attrs) do
    # A title is a display name and never unique: two lobbies may share one,
    # and a caller's title is kept as given. With none (a key that is absent,
    # nil or blank), the lobby gets a generated `lobby-<n>`.
    title_val = Map.get(attrs, "title") || Map.get(attrs, :title)

    has_title =
      case title_val do
        nil -> false
        v when is_binary(v) -> String.trim(v) != ""
        _ -> true
      end

    attrs =
      if has_title do
        # Caller provided a title — respect it as-is.
        attrs
      else
        # No title provided: generate a unique candidate using default base.
        title_key =
          cond do
            Map.has_key?(attrs, "title") -> SortKey.title()
            Map.has_key?(attrs, :title) -> :title
            true -> if(prefer_string_keys?(attrs), do: SortKey.title(), else: :title)
          end

        Map.put(attrs, title_key, unique_title_candidate(ChatType.lobby()))
      end

    case Gamend.Hooks.internal_call(:before_lobby_create, [attrs]) do
      {:ok, attrs} ->
        {:ok, normalize_changeset_params(attrs)}

      {:error, reason} ->
        {:error, {:hook_rejected, reason}}
    end
  end

  defp insert_lobby(attrs) do
    # The seat write refuses a host already seated elsewhere and rolls back
    # the insert with the rest of the transaction.
    with {:ok, lobby} <- Repo.insert(new_lobby_changeset(attrs)),
         {:ok, host} <-
           maybe_seat_host(lobby, Map.get(attrs, "host_id") || Map.get(attrs, :host_id)) do
      {:ok, {normalize_hostless_lobby(lobby), host}}
    end
  end

  defp announce_lobby_created(lobby, host) do
    AfterCommit.defer(fn ->
      if host do
        _ = invalidate_accounts_user_cache(host.id)
        _ = Accounts.broadcast_user_update(host)
      end

      _ = invalidate_lobby_cache(lobby.id)
      broadcast_lobbies({:lobby_created, lobby})

      Gamend.Async.run(fn ->
        Gamend.Hooks.internal_call(:after_lobby_create, [lobby])
      end)
    end)
  end

  defp normalize_hostless_lobby(%Lobby{hostless: true, host_id: host_id} = lobby)
       when host_id != nil do
    lobby
    |> Ecto.Changeset.change(%{host_id: nil})
    |> Repo.update()
    |> case do
      {:ok, updated} -> updated
      {:error, _} -> lobby
    end
  end

  defp normalize_hostless_lobby(%Lobby{} = lobby), do: lobby

  defp maybe_seat_host(_lobby, nil), do: {:ok, nil}
  defp maybe_seat_host(lobby, host_id), do: claim_seat(host_id, lobby.id)

  defp unique_title_candidate(base) when is_binary(base) do
    suffix = :erlang.unique_integer([:positive]) |> Integer.to_string()
    "#{base}-#{suffix}"
  end

  @doc """
  Writes the server-owned `webrtc_*` columns.

  Not castable through `update_lobby/2`, so a client `PATCH` cannot reach them.
  Go through `Gamend.Signaling.configure/2` rather than calling this.
  """
  @spec write_webrtc_config(Lobby.t(), map()) ::
          {:ok, Lobby.t()} | {:error, Ecto.Changeset.t() | :not_found}
  def write_webrtc_config(%Lobby{} = lobby, changes) when is_map(changes) do
    Repo.rescue_stale(:not_found, fn ->
      lobby
      |> Ecto.Changeset.change(changes)
      |> Repo.update()
    end)
    |> case do
      {:ok, updated} = ok ->
        _ = invalidate_lobby_cache(updated.id)
        broadcast_lobby(updated.id, {:lobby_updated, updated})
        ok

      {:error, :not_found} = gone ->
        gone

      {:error, changeset} = error ->
        Logger.warning(
          "webrtc config write failed lobby=#{lobby.id}: #{inspect(changeset.errors)}"
        )

        error
    end
  end

  @doc """
  Merges `patch` into the lobby's metadata, leaving untouched every key it does
  not mention.

  `update_lobby/2` replaces `metadata` wholesale, so a caller writing its own
  key silently wipes everyone else's — which is why a plugin's configuration
  must not live there. This merges at the top level, and serializes the
  read-modify-write so two concurrent merges cannot lose each other.

  Top-level only: a nested map is replaced, not merged into. Deep merge has no
  obvious answer for deleting a key or combining a list, and a rule nobody can
  predict is worse than one they can.
  """
  @merge_attempts 3

  @spec merge_metadata(Lobby.t(), map()) :: {:ok, Lobby.t()} | {:error, term()}
  def merge_metadata(%Lobby{} = lobby, patch) when is_map(patch) do
    patch = Gamend.Parse.string_keys(patch)

    Local.in_turn({:lobby_metadata_merge, lobby.id}, fn ->
      do_merge_metadata(lobby.id, patch, @merge_attempts)
    end)
  end

  # Optimistic, so the plugins' `before_lobby_update` hook (up to its timeout)
  # runs outside the lock: merge against a fresh read and ask the hook
  # unlocked, then write under the lock only if the metadata is still what the
  # merge started from. A concurrent merge starts it over. The read skips the
  # cache, which could hand back a version a merge already replaced.

  defp do_merge_metadata(lobby_id, patch, attempts) do
    with %Lobby{} = current <- Repo.get(Lobby, lobby_id) || {:error, :not_found},
         merged = Map.merge(current.metadata || %{}, patch),
         {:ok, attrs} <- run_before_lobby_update(current, %{metadata: merged}) do
      Gamend.Lock.serialize(:lobby, lobby_id, fn ->
        case Repo.get(Lobby, lobby_id) do
          %Lobby{metadata: metadata} = fresh when metadata == current.metadata ->
            apply_lobby_update(fresh, attrs)

          %Lobby{} ->
            :stale

          nil ->
            {:error, :not_found}
        end
      end)
      |> case do
        {:ok, :stale} when attempts > 1 -> do_merge_metadata(lobby_id, patch, attempts - 1)
        {:ok, :stale} -> {:error, :conflict}
        {:ok, result} -> result
        {:error, _} = error -> error
      end
    end
  end

  @doc """
  Updates an existing lobby.

  ## Attributes

  See `t:Gamend.Types.lobby_update_attrs/0` for available fields.
  """
  @spec update_lobby(Lobby.t(), Types.lobby_update_attrs()) ::
          {:ok, Lobby.t()} | {:error, Ecto.Changeset.t() | term()}
  def update_lobby(%Lobby{} = lobby, attrs) do
    with {:ok, attrs_to_use} <- run_before_lobby_update(lobby, attrs) do
      apply_lobby_update(lobby, attrs_to_use)
    end
  end

  # Prefer hook-returned attrs if it's a plain map; if the hook incorrectly
  # returns something else (eg. a struct) fall back to the original params we
  # received so updates from the form are not lost.
  defp run_before_lobby_update(lobby, attrs) do
    case Gamend.Hooks.internal_call(:before_lobby_update, [lobby, attrs]) do
      {:ok, returned} when is_map(returned) and not is_struct(returned) -> {:ok, returned}
      {:ok, _other} -> {:ok, attrs}
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  defp apply_lobby_update(lobby, attrs) do
    result =
      Repo.rescue_stale(:not_found, fn ->
        lobby
        |> Lobby.changeset(normalize_changeset_params(attrs))
        |> Repo.update()
      end)

    case result do
      {:ok, updated} ->
        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_lobby_updated, [updated])
        end)

        _ = invalidate_lobby_cache(updated.id)

        # After commit, with the members query: a lock around the update
        # (`merge_metadata/2`) need not wait on either. Members are
        # materialized once here so the per-socket channel fan-out serializes
        # the already-loaded list instead of each subscriber re-querying (was
        # O(N) queries / O(N²) rows per update).
        Gamend.AfterCommit.defer(fn ->
          with_members = %{updated | memberships: get_lobby_members(updated.id)}
          broadcast_lobby(updated.id, {:lobby_updated, with_members})
          broadcast_lobbies({:lobby_updated, updated, lobby.is_hidden})
        end)

        {:ok, updated}

      other ->
        other
    end
  end

  # Core owns the lifecycle field: a new lobby always starts in the initial
  # state, stamped, regardless of what the caller passed (state is not
  # castable, so this is the only way it gets set at insert).
  defp new_lobby_changeset(attrs) do
    %Lobby{}
    |> Lobby.changeset(attrs)
    |> Ecto.Changeset.foreign_key_constraint(:host_id)
    |> Ecto.Changeset.put_change(:state, States.initial())
    |> Ecto.Changeset.put_change(:state_changed_at, DateTime.utc_now(:second))
  end

  @doc """
  Client-initiated state change, subject to `can_manage_lobby?/2`.

  The lobby's authority already renames, locks, resizes and kicks, so `state`
  is no more powerful than what it holds, and "press Start" is a normal
  party-game action. A hostless matchmaking lobby with no pinned WebRTC host
  has no authority at all: move it with `transition_state/3` from server-side
  hooks instead.
  """
  @spec transition_state_by_host(User.t(), Lobby.t(), String.t()) ::
          {:ok, Lobby.t()} | {:error, :not_host | :invalid_state | term()}
  def transition_state_by_host(%User{} = user, %Lobby{} = lobby, state) do
    if can_manage_lobby?(user, lobby) do
      transition_state(lobby, state)
    else
      {:error, :not_host}
    end
  end

  @doc """
  Move a lobby to `state` (see `Gamend.Lobbies.States`).

  The only writer of `state`/`state_changed_at` — the columns are not castable,
  so a generic `update_lobby/2` can never move a lobby's state.

  The vocabulary is the game's: core only requires a sane string (non-empty,
  ≤ #{@max_state_length} bytes) and `before_lobby_state_change` enforces
  whatever words and ordering the game cares about. A same-state call is
  a no-op (so at-least-once hook/job retries are safe) and does not re-fire
  hooks. `after_lobby_state_changed` observes post-commit.

  Returns `{:ok, lobby}`, `{:error, :invalid_state}`,
  `{:error, {:hook_rejected, reason}}`, `{:error, :state_changed}` when
  another transition moved the lobby first (the hook approved a move out of a
  state it has left), or `{:error, :not_found}` when it was deleted.
  """
  @spec transition_state(Lobby.t(), String.t(), keyword()) ::
          {:ok, Lobby.t()}
          | {:error,
             :invalid_state | :state_changed | :not_found | {:hook_rejected, term()} | term()}
  def transition_state(%Lobby{} = lobby, state, opts \\ []) when is_binary(state) do
    cond do
      state == "" or byte_size(state) > @max_state_length ->
        {:error, :invalid_state}

      lobby.state == state ->
        {:ok, lobby}

      true ->
        do_transition_state(lobby, lobby.state, state, opts)
    end
  end

  defp do_transition_state(lobby, from, to, opts) do
    with :ok <- run_before_state_change(lobby, from, to, opts),
         {:ok, updated} <- write_state(lobby, from, to) do
      Gamend.Async.run(fn ->
        Gamend.Hooks.internal_call(:after_lobby_state_changed, [updated, from, to])
      end)

      _ = invalidate_lobby_cache(updated.id)

      payload = %{
        lobby_id: updated.id,
        from: from,
        to: to,
        state_changed_at: updated.state_changed_at
      }

      broadcast_lobby(updated.id, {:lobby_state_changed, payload})
      broadcast_lobbies({:lobby_updated, updated, updated.is_hidden})

      {:ok, updated}
    end
  end

  defp run_before_state_change(lobby, from, to, opts) do
    if Keyword.get(opts, :skip_hooks, false) do
      :ok
    else
      case Gamend.Hooks.internal_call(:before_lobby_state_change, [lobby, from, to]) do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, {:hook_rejected, reason}}
      end
    end
  end

  # The hook approved `from -> to`, so the write holds only while the lobby is
  # still in `from`: two transitions that both read the old state (a host's
  # Start and a server-side close) would otherwise both pass, the last write
  # winning and both broadcasting a move out of a state already left.
  defp write_state(lobby, from, to) do
    from(l in Lobby, where: l.id == ^lobby.id)
    |> where_state(from)
    |> Repo.compare_and_set(set: [state: to, state_changed_at: DateTime.utc_now(:second)])
    |> case do
      {:ok, _updated} = ok ->
        ok

      {:error, :precondition_failed} ->
        if Repo.get(Lobby, lobby.id), do: {:error, :state_changed}, else: {:error, :not_found}
    end
  end

  defp where_state(query, nil), do: where(query, [l], is_nil(l.state))
  defp where_state(query, state), do: where(query, [l], l.state == ^state)

  @doc """
  Deletes the given lobby and creates a fresh one in the same transaction.

  The old lobby's host is seated in the replacement by default. Pass
  `host_id` to choose another host, or `nil` for no host. Other members are
  detached, and the new lobby starts with the normal creation defaults.

  Both creation and deletion hooks apply. A failed replacement leaves the
  original lobby, members and scoped data intact. Reusing the old lobby
  after a successful replacement returns `{:error, :not_found}`.
  """
  @spec replace_lobby(Lobby.t(), Types.lobby_create_attrs()) ::
          {:ok, Lobby.t()} | {:error, term()}
  def replace_lobby(%Lobby{} = lobby, attrs) do
    attrs = normalize_changeset_params(attrs)
    host_key = if prefer_string_keys?(attrs), do: "host_id", else: :host_id
    do_replace_lobby(lobby, Map.put_new(attrs, host_key, lobby.host_id), nil)
  end

  @doc """
  Replaces a player-hosted lobby as its current host.
  """
  @spec replace_lobby_by_host(User.t(), Lobby.t(), Types.lobby_create_attrs()) ::
          {:ok, Lobby.t()} | {:error, term()}
  def replace_lobby_by_host(%User{id: host_id}, %Lobby{} = lobby, attrs)
      when is_binary(host_id) do
    attrs =
      attrs
      |> Map.drop([:hostless, :host_id, "hostless", "host_id"])
      |> Map.put(:host_id, host_id)

    do_replace_lobby(lobby, attrs, host_id)
  end

  defp do_replace_lobby(lobby, attrs, host_id) do
    with :ok <- authorize_replacement(lobby, host_id),
         :ok <- before_lobby_delete(lobby),
         {:ok, attrs} <- prepare_lobby_create(attrs) do
      Lock.serialize(:lobby, lobby.id, [give_way: true], fn ->
        # Re-read the exact lobby after taking its lock. A retry or a second
        # replacement cannot operate on its successor, and a concurrent leave
        # may already have handed this lobby to a different host.
        query = from l in Lobby, where: l.id == ^lobby.id

        with %Lobby{} = current <- Repo.one(Repo.lock_rows(query, :no_key_update)),
             :ok <- authorize_replacement(current, host_id),
             {:ok, {deleted, members}} <- delete_lobby_rows(current),
             {:ok, {replacement, host}} <- insert_lobby(attrs) do
          announce_lobby_deleted(deleted, members, host)
          announce_lobby_created(replacement, host)
          replacement
        else
          nil -> Repo.rollback(:not_found)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  defp authorize_replacement(_lobby, nil), do: :ok
  defp authorize_replacement(%Lobby{hostless: false, host_id: host_id}, host_id), do: :ok
  defp authorize_replacement(_lobby, _host_id), do: {:error, :not_host}

  @spec delete_lobby(Lobby.t()) ::
          {:ok, Lobby.t()} | {:error, :not_found | {:hook_rejected, term()}}
  def delete_lobby(%Lobby{} = lobby) do
    with :ok <- before_lobby_delete(lobby) do
      Lock.serialize(:lobby, lobby.id, [give_way: true], fn ->
        case delete_lobby_rows(lobby) do
          {:ok, {deleted, members}} ->
            announce_lobby_deleted(deleted, members, nil)
            deleted

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)
    end
  end

  defp before_lobby_delete(lobby) do
    case Gamend.Hooks.internal_call(:before_lobby_delete, [lobby]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  defp delete_lobby_rows(%Lobby{id: lobby_id} = lobby) do
    members = Repo.all(from u in User, where: u.lobby_id == ^lobby_id)

    _ =
      from(u in User, where: u.lobby_id == ^lobby_id)
      |> Repo.in_lock_order()
      |> Repo.update_all(set: [lobby_id: nil, lobby_joined_at: nil])

    _ = KV.delete_lobby_entries(lobby_id)

    with {:ok, deleted} <- Repo.rescue_stale(:not_found, fn -> Repo.delete(lobby) end) do
      {:ok, {deleted, members}}
    end
  end

  defp announce_lobby_deleted(deleted, members, replacement_host) do
    AfterCommit.defer(fn ->
      Enum.each(members, &invalidate_accounts_user_cache(&1.id))

      Enum.each(members, fn member ->
        # The replacement's creation announces the new seat for this user.
        unless replacement_host && member.id == replacement_host.id do
          _ = Accounts.broadcast_user_update(%{member | lobby_id: nil})
        end
      end)

      _ = invalidate_lobby_cache(deleted.id)
      broadcast_lobbies({:lobby_deleted, deleted.id, deleted.is_hidden})

      Gamend.Async.run(fn ->
        Gamend.Chat.cleanup_chat(ChatType.lobby(), deleted.id)
        Gamend.Hooks.internal_call(:after_lobby_deleted, [deleted])
      end)
    end)
  end

  @spec change_lobby(Lobby.t()) :: Ecto.Changeset.t()
  @spec change_lobby(Lobby.t(), map()) :: Ecto.Changeset.t()
  def change_lobby(%Lobby{} = lobby, attrs \\ %{}) do
    Lobby.changeset(lobby, attrs)
  end

  ## Membership helpers (minimal for now)

  # Seats `user_id` in `lobby_id`, only if the user is in no lobby: the one
  # write of a seat, shared by create, join and `Gamend.Parties`. Call it inside
  # the transaction that should roll back when it fails. It writes no
  # broadcast and runs no hook, so it is not an API for plugins.
  #
  # This is the guard, not a check made earlier: it reads the user's row from
  # the database (never the cache), locked, so two seats for one user cannot
  # both pass. The membership is the user's row, and a lobby's lock does not
  # cover it: two lobbies' locks let the same player into both, last write
  # winning. A lobby deleted since its caller read it answers `:not_found`
  # (`Repo.rescue_foreign_key/2`).
  #
  # The lock is `FOR NO KEY UPDATE`, not `FOR UPDATE`: create inserts the
  # lobby first, and its `host_id` foreign key takes `FOR KEY SHARE` on this
  # row. Two creates for one host each held that and waited on the other's
  # under `FOR UPDATE`, and Postgres aborted one with a deadlock.
  @doc false
  @spec claim_seat(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, User.t()} | {:error, :not_found | :already_in_lobby | Ecto.Changeset.t()}
  def claim_seat(user_id, lobby_id) do
    row = from(u in User, where: u.id == ^user_id)

    Repo.rescue_foreign_key(:not_found, fn ->
      case Repo.one(Repo.lock_rows(row, :no_key_update)) do
        nil ->
          {:error, :not_found}

        %User{lobby_id: nil} = user ->
          user
          |> Ecto.Changeset.change(%{lobby_id: lobby_id, lobby_joined_at: DateTime.utc_now()})
          |> Repo.update()

        %User{} ->
          {:error, :already_in_lobby}
      end
    end)
  end

  @spec create_membership(%{lobby_id: Ecto.UUID.t(), user_id: Ecto.UUID.t()}) ::
          {:ok, User.t()}
          | {:error, :not_found | :already_in_lobby | Ecto.Changeset.t() | term()}
  def create_membership(%{lobby_id: lobby_id, user_id: user_id} = _attrs) do
    with {:ok, updated_user} <- claim_seat(user_id, lobby_id) do
      _ = invalidate_accounts_user_cache(updated_user.id)
      _ = Accounts.broadcast_user_update(updated_user)
      _ = Accounts.broadcast_member_update(updated_user)
      announce_join(updated_user, get_lobby(lobby_id), lobby_id)
      {:ok, updated_user}
    end
  end

  defp announce_join(user, lobby, lobby_id) do
    broadcast_lobby(lobby_id, {:user_joined, lobby_id, user.id})
    broadcast_membership_changed(lobby_id, lobby)

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_lobby_join, [user, lobby])
      report_join_quest_event(user.id, lobby)
    end)
  end

  defp report_join_quest_event(_user_id, nil), do: :ok

  defp report_join_quest_event(user_id, lobby) do
    Gamend.Quests.report_event(user_id, "lobby_joined", 1, %{"lobby_id" => lobby.id})
  end

  # Clears the seat the caller read, and only that one: `user` is often a
  # cached copy, and a player who took a seat elsewhere since must keep it.
  @spec delete_membership(User.t()) :: {:ok, User.t()} | {:error, :not_in_lobby}
  def delete_membership(%Gamend.Accounts.User{lobby_id: nil}), do: {:error, :not_in_lobby}

  def delete_membership(%Gamend.Accounts.User{} = user) do
    previous_lobby_id = user.lobby_id

    from(u in User, where: u.id == ^user.id and u.lobby_id == ^previous_lobby_id)
    |> Repo.compare_and_set(
      set: [lobby_id: nil, lobby_joined_at: nil, updated_at: DateTime.utc_now(:second)]
    )
    |> case do
      {:error, :precondition_failed} ->
        {:error, :not_in_lobby}

      {:ok, updated} = ok ->
        _ = invalidate_accounts_user_cache(updated.id)
        _ = clear_lobby_scoped_kv(updated.id, previous_lobby_id)
        _ = Accounts.broadcast_user_update(updated)
        _ = Accounts.broadcast_member_update(updated)
        ok
    end
  end

  @spec leave_lobby(User.t()) :: {:ok, term()} | {:error, term()}
  def leave_lobby(%User{id: user_id}) do
    case Accounts.get_user(user_id) do
      nil ->
        {:error, :not_in_lobby}

      %Gamend.Accounts.User{lobby_id: nil} ->
        {:error, :not_in_lobby}

      %Gamend.Accounts.User{} = membership ->
        case get_lobby(membership.lobby_id) do
          nil ->
            delete_membership(membership)

          lobby ->
            do_leave_lobby(membership, lobby, user_id)
        end
    end
  end

  defp do_leave_lobby(membership, lobby, user_id) do
    lobby_id = lobby.id

    # The lobby's lock, as join and delete take: "no one is left, so delete
    # it" spans the members and the lobby, and a join landing in between was
    # cleared by the foreign key while being told it had joined. Seat and host
    # are decided on the rows as they are now: a leave just before may have
    # handed this player the host, or a kick unseated them.
    result =
      Lock.serialize(:lobby, lobby_id, [give_way: true], fn ->
        unseat =
          from(u in User, where: u.id == ^user_id and u.lobby_id == ^lobby_id)
          |> Repo.update_all(
            set: [lobby_id: nil, lobby_joined_at: nil, updated_at: DateTime.utc_now(:second)]
          )

        case unseat do
          {1, _} -> handle_host_transfer(Repo.get(Lobby, lobby_id), user_id, membership.id)
          {0, _} -> Repo.rollback(:not_in_lobby)
        end
      end)

    # Let plugins react to the state that is about to be wiped (e.g. bank cargo
    # collected in a level the player is abandoning). Runs synchronously, before
    # the KV clear, and only when the leave actually committed.
    if match?({:ok, _}, result), do: run_before_lobby_leave(user_id, lobby)

    _ = clear_lobby_scoped_kv(user_id, lobby_id)
    # The check is about who is present; a leaver stops being part of it, and
    # the remaining members may now all be ready.
    _ = Gamend.ReadyChecks.remove_member(lobby_id, user_id)

    result
    |> broadcast_leave_result(lobby, user_id)
    |> maybe_run_after_lobby_leave(user_id, lobby)
  end

  defp run_before_lobby_leave(user_id, lobby) do
    case Accounts.get_user(user_id) do
      %User{} = user -> Gamend.Hooks.internal_call(:before_lobby_leave, [user, lobby])
      _ -> :ok
    end
  rescue
    exception ->
      Logger.warning("before_lobby_leave hook failed: #{Exception.message(exception)}")
      :ok
  end

  # Per-member lobby state (ready flags, loadouts, character picks) is stored as
  # KV scoped to (user_id, lobby_id). It belongs to the membership, not the user,
  # so it dies with the membership — otherwise a leave and rejoin would silently
  # restore stale state. Lobby deletion is already covered by the cascade on
  # kv_entries.lobby_id.
  defp clear_lobby_scoped_kv(user_id, lobby_id)
       when is_binary(user_id) and is_binary(lobby_id) do
    Gamend.KV.delete_user_lobby_entries(user_id, lobby_id)
  end

  defp clear_lobby_scoped_kv(_user_id, _lobby_id), do: 0

  defp handle_host_transfer(nil, _user_id, _membership_id), do: :ok

  defp handle_host_transfer(lobby, user_id, membership_id) do
    # if user was host, transfer host or delete lobby if empty
    if lobby.host_id == user_id and not lobby.hostless do
      remaining =
        Repo.all(
          from u in Gamend.Accounts.User,
            where: u.lobby_id == ^lobby.id and u.id != ^membership_id
        )

      case Enum.sort_by(remaining, &seat_order/1) do
        [%Gamend.Accounts.User{id: new_host_id} | _] ->
          _ = Repo.update(Ecto.Changeset.change(lobby, %{host_id: new_host_id}))
          _ = invalidate_lobby_cache(lobby.id)
          {:host_changed, new_host_id}

        [] ->
          # no members left - delete lobby
          _ = Repo.delete(lobby)
          _ = invalidate_lobby_cache(lobby.id)
          :lobby_deleted
      end
    else
      :ok
    end
  end

  # The member seated longest first. A seat taken before `lobby_joined_at`
  # existed has none: it is older than every seat that has one, and those
  # order among themselves by the account's age.
  defp seat_order(%User{lobby_joined_at: nil, inserted_at: inserted_at}),
    do: {0, DateTime.to_unix(inserted_at, :microsecond)}

  defp seat_order(%User{lobby_joined_at: joined_at}),
    do: {1, DateTime.to_unix(joined_at, :microsecond)}

  defp broadcast_leave_result(result, %Lobby{id: lobby_id} = lobby, user_id) do
    case result do
      {:ok, :lobby_deleted} ->
        Gamend.Async.run(fn -> Gamend.Chat.cleanup_chat(ChatType.lobby(), lobby_id) end)
        _ = invalidate_accounts_user_cache(user_id)
        _ = invalidate_lobby_cache(lobby_id)
        maybe_broadcast_user_updated(user_id)
        maybe_broadcast_member_updated(user_id)
        broadcast_lobbies({:lobby_deleted, lobby_id, lobby.is_hidden})
        result

      {:ok, {:host_changed, new_host_id}} ->
        _ = invalidate_accounts_user_cache(user_id)
        _ = invalidate_lobby_cache(lobby_id)
        maybe_broadcast_user_updated(user_id)
        maybe_broadcast_member_updated(user_id)
        broadcast_lobby(lobby_id, {:user_left, lobby_id, user_id})
        broadcast_lobby(lobby_id, {:host_changed, lobby_id, new_host_id})
        broadcast_membership_changed(lobby_id, lobby)
        updated_lobby = get_lobby(lobby_id)

        if updated_lobby do
          Gamend.Async.run(fn ->
            Gamend.Hooks.internal_call(:after_lobby_host_change, [updated_lobby, new_host_id])
          end)
        end

        result

      {:ok, _} ->
        _ = invalidate_accounts_user_cache(user_id)
        _ = invalidate_lobby_cache(lobby_id)
        maybe_broadcast_user_updated(user_id)
        maybe_broadcast_member_updated(user_id)
        broadcast_lobby(lobby_id, {:user_left, lobby_id, user_id})
        broadcast_membership_changed(lobby_id, lobby)
        result

      _ ->
        result
    end
  end

  defp maybe_broadcast_member_updated(user_id) when is_binary(user_id) do
    case Accounts.get_user(user_id) do
      %User{} = user -> Accounts.broadcast_member_update(user)
      nil -> :ok
    end
  end

  defp maybe_broadcast_user_updated(user_id) when is_binary(user_id) do
    # `invalidate_accounts_user_cache/1` above ensures this refetch isn't stale.
    case Accounts.get_user(user_id) do
      %User{} = user ->
        _ = Accounts.broadcast_user_update(user)
        :ok

      _ ->
        :ok
    end
  end

  defp maybe_run_after_lobby_leave(result, user_id, lobby) do
    case result do
      {:ok, _} ->
        updated_user = Accounts.get_user(user_id)

        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_lobby_leave, [updated_user, lobby])
        end)

        result

      _ ->
        result
    end
  end

  @doc """
  Kick a user from a lobby. Only the lobby's authority can, per
  `can_manage_lobby?/2`.

  Returns {:ok, user} on success, {:error, reason} on failure.
  """
  @spec kick_user(User.t(), Lobby.t(), User.t()) :: {:ok, User.t()} | {:error, term()}
  def kick_user(%User{id: host_id} = host, %Lobby{id: lobby_id}, %User{id: target_id}) do
    lobby = get_lobby(lobby_id)

    cond do
      is_nil(lobby) ->
        {:error, :not_found}

      not can_manage_lobby?(host, lobby) ->
        {:error, :not_host}

      target_id == host_id ->
        {:error, :cannot_kick_self}

      true ->
        case Accounts.get_user(target_id) do
          nil ->
            {:error, :not_found}

          %Gamend.Accounts.User{lobby_id: ^lobby_id} = membership ->
            do_kick_membership(membership, host_id, lobby)

          _ ->
            {:error, :not_in_lobby}
        end
    end
  end

  def kick_user(_host, _lobby, _target), do: {:error, :invalid}

  defp do_kick_membership(membership, host_id, lobby) do
    host_user = Accounts.get_user(host_id) || %Gamend.Accounts.User{id: host_id}

    case Gamend.Hooks.internal_call(:before_lobby_kick, [
           host_user,
           membership,
           lobby
         ]) do
      {:ok, _} ->
        result = unseat_kicked(host_user, membership.id, lobby.id)

        case result do
          {:ok, updated} ->
            _ = invalidate_accounts_user_cache(membership.id)
            _ = clear_lobby_scoped_kv(membership.id, lobby.id)
            _ = Gamend.ReadyChecks.remove_member(lobby.id, membership.id)
            _ = Accounts.broadcast_user_update(updated)
            _ = Accounts.broadcast_member_update(updated)

            Gamend.Async.run(fn ->
              Gamend.Hooks.internal_call(:after_lobby_kick, [
                host_user,
                membership,
                lobby
              ])
            end)

            broadcast_lobby(lobby.id, {:user_kicked, lobby.id, membership.id})
            broadcast_membership_changed(lobby.id, lobby)

            # Notify the kicked user
            lobby_title = lobby.title || ""

            Gamend.Notifications.admin_create_notification(
              host_id,
              membership.id,
              %{
                "title" => "Removed from #{lobby_title}",
                "content" => "",
                "metadata" => %{
                  "type" => NotificationType.lobby_kicked(),
                  "lobby_id" => lobby.id,
                  "lobby_name" => lobby_title
                }
              }
            )

            result

          _ ->
            result
        end

      {:error, reason} ->
        {:error, {:hook_rejected, reason}}
    end
  end

  # Under the lobby's lock, as a leave takes, with authority and seat read as
  # they are now: a leave may have handed the host over, or the target left
  # and sat down elsewhere, since they were read.
  defp unseat_kicked(host_user, target_id, lobby_id) do
    Lock.serialize(:lobby, lobby_id, fn ->
      with %Lobby{} = current <- Repo.get(Lobby, lobby_id),
           true <- can_manage_lobby?(host_user, current),
           {1, _} <-
             from(u in User, where: u.id == ^target_id and u.lobby_id == ^lobby_id)
             |> Repo.update_all(
               set: [lobby_id: nil, lobby_joined_at: nil, updated_at: DateTime.utc_now(:second)]
             ) do
        Repo.get!(User, target_id)
      else
        nil -> Repo.rollback(:not_found)
        false -> Repo.rollback(:not_host)
        {0, _} -> Repo.rollback(:not_in_lobby)
      end
    end)
  end

  @doc """
  Whether `user` holds authority over `lobby` — the one rule behind editing it,
  moving its `state`, kicking from it, opening its ready checks and moderating
  its chat. Every one of those gates asks this and nothing else.

  Two users hold it:

    * the **host of a host-managed lobby**. Hostless lobbies (matchmaking's)
      belong to nobody, so their `host_id` is nil and this branch never fires.

    * the **pinned WebRTC host**, seated in the lobby or not. Only
      `Gamend.Signaling.configure/2` writes `webrtc_host_id` and no
      player-facing route reaches it, so this is the game designating a
      server, bot or peer as the lobby's authority — the one way a hostless
      matchmaking lobby gets an owner. It is the pinned host alone: the
      `webrtc_host_id || host_id` fallback `Gamend.Signaling.config/1` applies
      is about who relays packets, not who commands the lobby.
  """
  @spec can_manage_lobby?(User.t() | nil, Lobby.t() | nil) :: boolean()
  def can_manage_lobby?(%User{id: user_id}, %Lobby{} = lobby) do
    user_id == lobby.webrtc_host_id or
      (not lobby.hostless and lobby.host_id == user_id)
  end

  def can_manage_lobby?(nil, _lobby), do: false
  def can_manage_lobby?(_user, nil), do: false

  @doc """
  Whether `user` may read `lobby`'s details.

  Hiding a lobby takes it out of public listings; it does not hide it from the
  people already inside. Those are its members and its signaling host — which
  for a hostless matchmaking lobby is the game server running the room rather
  than any player, so it is never a member. Everyone else sees only lobbies
  that are not hidden.
  """
  @spec can_view_lobby?(User.t() | nil, Lobby.t() | nil) :: boolean()
  def can_view_lobby?(_user, nil), do: false
  def can_view_lobby?(nil, %Lobby{is_hidden: hidden}), do: not hidden

  def can_view_lobby?(%User{} = user, %Lobby{} = lobby) do
    not lobby.is_hidden or user.lobby_id == lobby.id or can_manage_lobby?(user, lobby)
  end

  @doc """
  Check if a lobby can be spectated (watched by non-members).

  A lobby is spectatable if it is not hidden, not locked and not
  password-protected.

  The password clause matters because spectating is not a read-only peek: the
  channel subscribes the spectator to lobby chat and hands them an after-join
  payload built with the full member list. The password gated the HTTP join and
  nothing on the channel, so it protected participation while leaving the
  conversation and the roster open to anyone who knew the lobby id.
  """
  @spec spectatable?(Lobby.t()) :: boolean()
  def spectatable?(%Lobby{is_hidden: true}), do: false
  def spectatable?(%Lobby{is_locked: true}), do: false
  def spectatable?(%Lobby{password_hash: hash}) when is_binary(hash), do: false
  def spectatable?(%Lobby{}), do: true

  @doc """
  Client-initiated lobby update, subject to `can_manage_lobby?/2`.

  A hostless matchmaking lobby with no pinned WebRTC host has no authority, so
  none of its members may edit it — one could otherwise rewrite `metadata`,
  `max_users`, `password_hash` and the visibility flags of a ranked match it
  merely happens to be in. Server-side code (hooks, jobs, matchmaking, admin)
  uses `update_lobby/2` instead.
  """
  @spec update_lobby_by_host(User.t(), Lobby.t(), Types.lobby_update_attrs()) ::
          {:ok, Lobby.t()} | {:error, :not_host | :too_small | Ecto.Changeset.t() | term()}
  def update_lobby_by_host(%User{} = user, %Lobby{} = lobby, attrs) do
    if can_manage_lobby?(user, lobby) do
      with {:ok, attrs} <- attrs |> take_client_update_fields() |> hash_password() do
        new_max = Map.get(attrs, "max_users") || Map.get(attrs, :max_users)

        if is_nil(new_max) do
          update_lobby(lobby, attrs)
        else
          validate_and_update_max_users(lobby, attrs, new_max)
        end
      end
    else
      {:error, :not_host}
    end
  end

  # The fields a lobby's host may set, and only those.
  #
  # `Lobby.changeset/2` also casts `host_id`, `hostless` and `password_hash`,
  # which are server-owned: the controller forwarded every parameter, so a host
  # could hand ownership to someone else, write the password hash directly
  # (skipping hashing), or set `hostless` — which makes `can_manage_lobby?/2`
  # false for everyone and leaves the lobby permanently unmanageable. `slowdown`
  # is included because hosts do set it; the password is hashed downstream.
  @client_lobby_fields ~w(title max_users is_hidden is_locked password metadata slowdown)

  defp take_client_update_fields(attrs) when is_map(attrs) do
    allowed = @client_lobby_fields ++ Enum.map(@client_lobby_fields, &String.to_existing_atom/1)
    Map.take(attrs, allowed)
  end

  defp validate_and_update_max_users(lobby, attrs, new_max) do
    # ensure new_max is an integer
    new_max = to_int_or_nil(new_max)

    current_count =
      Repo.one(
        from(u in Gamend.Accounts.User,
          where: u.lobby_id == ^lobby.id,
          select: count(u.id)
        )
      ) || 0

    if new_max < current_count do
      {:error, :too_small}
    else
      update_lobby(lobby, attrs)
    end
  end

  # Argon2id, as account passwords are (`PasswordHash`): bcrypt at cost 12
  # spends ~250ms of CPU on every join attempt, ten times Argon2id's here, and
  # a join is something any signed-in player can repeat. A bcrypt hash still
  # verifies.
  #
  # The plain password is capped at `max_lobby_password` before it is hashed:
  # the hash has a fixed length, so the changeset cannot see the original.
  #
  # An empty password is none: it clears the lobby's, and is never hashed (a
  # hash of "" locks the lobby behind a password nobody set).
  defp hash_password(attrs) when is_map(attrs) do
    case password_key(attrs) do
      nil ->
        {:ok, attrs}

      key ->
        password = Map.fetch!(attrs, key)
        max = Gamend.Limits.get(:max_lobby_password)

        if is_binary(password) and String.length(password) > max do
          {:error, password_too_long(max)}
        else
          hash_key = if is_binary(key), do: "password_hash", else: :password_hash
          hash = if password != "", do: PasswordHash.hash(password)

          {:ok, attrs |> Map.delete(key) |> Map.put(hash_key, hash)}
        end
    end
  end

  defp hash_password(other), do: {:ok, other}

  defp password_key(attrs) do
    Enum.find(["password", :password], &(Map.get(attrs, &1) != nil))
  end

  defp password_too_long(max) do
    %Lobby{}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.add_error(:password, "should be at most %{count} character(s)",
      count: max,
      validation: :length,
      kind: :max,
      type: :string
    )
  end

  defp normalize_changeset_params(attrs) when is_map(attrs) do
    keys = Map.keys(attrs)
    has_string = Enum.any?(keys, &is_binary/1)
    has_atom = Enum.any?(keys, &is_atom/1)

    if has_string and has_atom do
      Map.new(attrs, fn {k, v} ->
        if is_atom(k), do: {Atom.to_string(k), v}, else: {k, v}
      end)
    else
      attrs
    end
  end

  defp normalize_changeset_params(other), do: other

  defp prefer_string_keys?(attrs) when is_map(attrs) do
    Enum.any?(Map.keys(attrs), &is_binary/1)
  end

  @spec list_memberships_for_lobby(Ecto.UUID.t()) :: [User.t()]
  def list_memberships_for_lobby(lobby_id) do
    from(u in Gamend.Accounts.User, where: u.lobby_id == ^lobby_id)
    |> Repo.all()
  end

  @doc """
  Attempt to find an open lobby matching the given criteria and join it, or
  create a new lobby if none matches.

  Signature: quick_join(user, title \\ nil, max_users \\ nil, metadata \\ %{})

  - If the user is already in a lobby returns {:error, :already_in_lobby}
  - On successful join or creation returns {:ok, lobby}
  - Propagates errors from join or create flows
  """
  @spec quick_join(User.t()) ::
          {:ok, Lobby.t()} | {:error, :already_in_lobby | Ecto.Changeset.t() | term()}
  @spec quick_join(User.t(), String.t() | nil) ::
          {:ok, Lobby.t()} | {:error, :already_in_lobby | Ecto.Changeset.t() | term()}
  @spec quick_join(User.t(), String.t() | nil, integer() | nil) ::
          {:ok, Lobby.t()} | {:error, :already_in_lobby | Ecto.Changeset.t() | term()}
  @spec quick_join(User.t(), String.t() | nil, integer() | nil, map()) ::
          {:ok, Lobby.t()} | {:error, :already_in_lobby | Ecto.Changeset.t() | term()}
  def quick_join(%User{id: _user_id} = user, title \\ nil, max_users \\ nil, metadata \\ %{}) do
    # reload user in case their membership changed since the caller was loaded
    user = Accounts.get_user(user.id)

    if user && user.lobby_id do
      {:error, :already_in_lobby}
    else
      # base query: only consider visible/unlocked and non-passworded lobbies
      # quick_join prioritizes public, passwordless matches to avoid prompting for password
      q =
        from(l in Lobby,
          where: l.is_hidden == false and l.is_locked == false and is_nil(l.password_hash)
        )

      q =
        if is_nil(max_users) do
          q
        else
          from(l in q, where: l.max_users == ^max_users)
        end

      # The metadata filter is in the query, before the limit: filtered after
      # it, five older lobbies with other metadata hid every one that matched.
      q = where_metadata_matches(q, metadata)

      # order candidates deterministically by insertion time and limit how many we try
      max_candidates = 5

      candidates =
        Repo.all(from(l in q, order_by: [asc: l.inserted_at], limit: ^max_candidates))

      # Try candidates in order — if a candidate fails due to full, move to next.
      tried =
        Enum.reduce_while(candidates, {:none, []}, fn lobby, _acc ->
          if lobby_matches_metadata?(lobby, metadata) do
            attempt_quick_join(user, lobby)
          else
            {:cont, {:none, []}}
          end
        end)

      case tried do
        {:ok, %Lobby{} = lobby} ->
          {:ok, lobby}

        {:error, _} = err ->
          err

        {:none, _} ->
          # no match found -> create a new lobby with the provided params
          attrs = %{}
          attrs = if title, do: Map.put(attrs, :title, title), else: attrs
          attrs = if max_users, do: Map.put(attrs, :max_users, max_users), else: attrs

          attrs =
            if metadata && metadata != %{}, do: Map.put(attrs, :metadata, metadata), else: attrs

          attrs = Map.put(attrs, :host_id, user.id)

          case create_lobby(attrs) do
            {:ok, lobby} -> {:ok, lobby}
            other -> other
          end
      end
    end
  end

  # Unlike the other contexts this one runs the query. The window itself comes
  # from `Gamend.Query`, which clamps to the *configured* `max_page_size` — the
  # hard-coded 1000 here ignored it.
  defp paginate(q, opts), do: q |> Gamend.Query.maybe_page(opts) |> Repo.all()

  @doc false
  # `lobby_matches_metadata?/2` as a query condition, so a quick join limits
  # the candidates that match rather than matching the first few: every key
  # given a non-nil value is present in the lobby's metadata and its text holds
  # that value. The text is the JSON value's (`->>`), which is also what
  # `to_string/1` gives for strings, numbers and, on Postgres, booleans.
  # SQLite's `->>` answers a boolean as 1 or 0, so there the JSON text (`->`)
  # names it `true` or `false`, as `to_string/1` does. The candidates still
  # pass `lobby_matches_metadata?/2`.
  @spec where_metadata_matches(Ecto.Queryable.t(), map() | nil) :: Ecto.Query.t()
  def where_metadata_matches(query, metadata) do
    (metadata || %{})
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Enum.reduce(from(l in query), fn {key, value}, q ->
      from(l in q, where: ^metadata_holds(to_string(key), to_string(value)))
    end)
  end

  defp metadata_holds(key, value) do
    if AdvisoryLock.postgres?() do
      dynamic([l], fragment("strpos(? ->> CAST(? AS TEXT), ?) > 0", l.metadata, ^key, ^value))
    else
      dynamic(
        [l],
        fragment(
          "instr(CASE ? -> CAST(? AS TEXT) WHEN 'true' THEN 'true' WHEN 'false' THEN 'false' ELSE ? ->> CAST(? AS TEXT) END, ?) > 0",
          l.metadata,
          ^key,
          l.metadata,
          ^key,
          ^value
        )
      )
    end
  end

  @doc false
  def lobby_matches_metadata?(lobby, metadata) do
    Enum.all?(Map.to_list(metadata || %{}), fn
      {_k, v} when is_nil(v) ->
        true

      {k, v} ->
        case Map.get(lobby.metadata || %{}, k) do
          nil -> false
          existing -> String.contains?(to_string(existing), to_string(v))
        end
    end)
  end

  # A candidate that will not take this user is simply not a match: try the
  # next one, and fall through to creating a lobby if none of them will.
  #
  # Only `:full` moved on before, so a game rejecting one candidate in
  # `before_lobby_join` — the callback that owns "may this user join THIS
  # lobby", e.g. because that lobby is already mid-match — failed the whole
  # quick join and handed the player an error where a fresh lobby was the
  # obvious answer.
  defp attempt_quick_join(user, lobby) do
    case do_join(user.id, lobby, %{}) do
      {:ok, _} -> {:halt, {:ok, lobby}}
      {:error, :full} -> {:cont, {:none, []}}
      # A block with someone seated there: another lobby, and no 403 telling
      # the player that someone in this one blocked them.
      {:error, :blocked} -> {:cont, {:none, []}}
      # Disbanded after the candidates were read: try the next one.
      {:error, :not_found} -> {:cont, {:none, []}}
      {:error, {:hook_rejected, _reason}} -> {:cont, {:none, []}}
      other -> {:halt, other}
    end
  end

  # `String.to_integer/1` raises on anything non-numeric, and these values come
  # straight from query strings and request bodies — so `?min_users=abc` was a
  # 500 rather than a validation error. Returns nil for unparseable input, which
  # every caller reads as "no filter" / "not supplied".
  defp to_int_or_nil(value) when is_integer(value), do: value

  defp to_int_or_nil(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp to_int_or_nil(_value), do: nil
end
