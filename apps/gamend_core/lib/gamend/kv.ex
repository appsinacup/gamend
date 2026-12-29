defmodule Gamend.KV do
  @moduledoc """
  Generic key/value storage.

  This is intentionally minimal and un-opinionated.

  If you want namespacing, encode it in `key` (e.g. `"my_game:key1"`).
  If you want per-user values, pass `user_id: ...` to `get/2`, `put/4`, and `delete/2`.
  If you want per-lobby values, pass `lobby_id: ...` to the same functions.
  You can also pass both to scope a key to a user within a lobby.

  This module uses the app cache (`Gamend.Cache`) as a best-effort read cache.
  Writes update the cache and deletes evict it.

  A key the host computes from other state (`Gamend.KV.Computed`) is read
  through `get/2` like a stored one and stored nowhere; its subscribers hear
  `{:kv_stale, ...}` when it moves.
  """

  import Ecto.Query

  alias Gamend.KV.Computed
  alias Gamend.KV.Entry
  alias Gamend.Repo

  @typedoc """
  Value stored for a key. This is an arbitrary map and should contain JSON-serializable data.
  """
  @type value :: map()

  @typedoc """
  Metadata stored alongside a value. Typically a small map with auxiliary fields.
  """
  @type metadata :: map()

  @typedoc """
  Payload returned by `get/1` and `get/2`.
  """
  @type payload :: %{value: value(), metadata: metadata()}

  @typedoc """
  Attributes used when creating or updating entries.

  Expected keys (atom keys recommended):
  - `:key` — the entry key (`String.t()`)
    - `:user_id` — optional user id (`String.t()`)
    - `:lobby_id` — optional lobby id (`String.t()`)
  - `:value` — the stored value (`value()`)
  - `:metadata` — optional metadata (`metadata()`)
  """
  @type attrs :: %{
          required(:key) => String.t(),
          optional(:user_id) => String.t(),
          optional(:lobby_id) => String.t(),
          required(:value) => value(),
          optional(:metadata) => metadata()
        }

  @typedoc """
  Options accepted by `list_entries/1` and `count_entries/1`.

  Keys (all optional):
  - `:page` — page number (`pos_integer()`, defaults to `1`)
  - `:page_size` — page size (`pos_integer()`, defaults to `50`)
  - `:user_id` — filter by user id (`Ecto.UUID.t()`)
  - `:lobby_id` — filter by lobby id (`Ecto.UUID.t()`)
  - `:global_only` — when true, only return global entries (where `user_id` and `lobby_id` are `nil`) (`boolean()`)
  - `:key` — substring filter (`String.t()`)
  """
  @type list_opts :: [
          page: pos_integer(),
          page_size: pos_integer(),
          user_id: Ecto.UUID.t(),
          lobby_id: Ecto.UUID.t(),
          global_only: boolean(),
          key: String.t()
        ]

  @typedoc "Options of `put/4` and `delete/2`: the key's scope, and `:skip_hooks`."
  @type write_opts :: [
          user_id: Ecto.UUID.t() | nil,
          lobby_id: Ecto.UUID.t() | nil,
          skip_hooks: boolean()
        ]

  @typedoc "Why a write failed: an invalid entry, or the game's hook refused it."
  @type write_error :: Ecto.Changeset.t() | {:hook_rejected, term()}

  @pubsub Gamend.PubSub

  # What `get/2` caches for a key with no row.
  @missing :kv_missing

  @doc """
  Subscribe the current process to changes for a specific key/scope. A part
  of a computed family (`word_pools:fr`) hears its own moves here; a move of
  every part is the family's (`subscribe_family/2`).
  """
  @spec subscribe(String.t(), keyword()) :: :ok | {:error, term()}
  def subscribe(key, opts \\ []) when is_binary(key) and is_list(opts) do
    Phoenix.PubSub.subscribe(
      @pubsub,
      topic(key, Keyword.get(opts, :user_id), Keyword.get(opts, :lobby_id))
    )
  end

  @doc """
  Whether `caller` may read an entry under `access` (what `before_kv_get/2`
  answered), for the entry of `user_id` / `lobby_id`. The one rule for the
  REST read and the socket's `kv:subscribe` / `kv:subscribe_many`.
  """
  @spec read_allowed?(atom(), Gamend.Accounts.User.t() | nil, String.t() | nil, String.t() | nil) ::
          boolean()
  def read_allowed?(:public, _caller, _user_id, _lobby_id), do: true
  def read_allowed?(:owner_only, caller, user_id, _lobby_id), do: owns?(caller, user_id)

  def read_allowed?(:lobby_members_only, caller, _user_id, lobby_id),
    do: in_lobby?(caller, lobby_id)

  def read_allowed?(:owner_or_lobby_member, caller, user_id, lobby_id),
    do: owns?(caller, user_id) or in_lobby?(caller, lobby_id)

  def read_allowed?(:admin_only, %Gamend.Accounts.User{is_admin: true}, _user_id, _lobby_id),
    do: true

  def read_allowed?(_access, _caller, _user_id, _lobby_id), do: false

  defp owns?(%Gamend.Accounts.User{id: id}, user_id), do: is_binary(user_id) and id == user_id
  defp owns?(_caller, _user_id), do: false

  defp in_lobby?(%Gamend.Accounts.User{lobby_id: id}, lobby_id),
    do: is_binary(lobby_id) and id == lobby_id

  defp in_lobby?(_caller, _lobby_id), do: false

  @doc """
  `data` heard as `key`'s new value by its subscribers (`subscribe/2`, a
  client's `kv:subscribe`), a `kv_updated` with nothing written: for a row a
  writer holds in memory and writes later. `opts`: `:user_id`, `:lobby_id`.
  """
  @spec announce(String.t(), term(), keyword()) :: :ok | {:error, term()}
  def announce(key, data, opts \\ []) when is_binary(key) and is_list(opts) do
    user_id = Keyword.get(opts, :user_id)
    lobby_id = Keyword.get(opts, :lobby_id)

    Gamend.Broadcast.publish(
      topic(key, user_id, lobby_id),
      {:kv_updated, %{key: key, user_id: user_id, lobby_id: lobby_id, data: data, metadata: %{}}}
    )
  end

  @doc """
  Subscribe the current process to the moves of every part of the computed
  family `family` (`"word_pools:*"`, `Gamend.KV.Computed`) in a scope: a
  `from` key with no `*` written, or `refresh/2` of the family, arrives as
  `{:kv_stale, %{key: "word_pools:*", ...}}`, for the subscriber to read
  again each part it holds. Once however many times it is asked; the user
  channel does it for the parts a client subscribes to.
  """
  @spec subscribe_family(String.t(), keyword()) :: :ok | {:error, term()}
  def subscribe_family(family, opts \\ []) when is_binary(family) and is_list(opts) do
    topic = topic(family, Keyword.get(opts, :user_id), Keyword.get(opts, :lobby_id))
    :ok = Phoenix.PubSub.unsubscribe(@pubsub, topic)
    Phoenix.PubSub.subscribe(@pubsub, topic)
  end

  @doc "Undo `subscribe_family/2`."
  @spec unsubscribe_family(String.t(), keyword()) :: :ok
  def unsubscribe_family(family, opts \\ []) when is_binary(family) and is_list(opts) do
    Phoenix.PubSub.unsubscribe(
      @pubsub,
      topic(family, Keyword.get(opts, :user_id), Keyword.get(opts, :lobby_id))
    )
  end

  @doc """
  Unsubscribe the current process from changes for a specific key/scope.
  """
  @spec unsubscribe(String.t(), keyword()) :: :ok | {:error, term()}
  def unsubscribe(key, opts \\ []) when is_binary(key) and is_list(opts) do
    Phoenix.PubSub.unsubscribe(
      @pubsub,
      topic(key, Keyword.get(opts, :user_id), Keyword.get(opts, :lobby_id))
    )
  end

  defp topic(key, nil, nil), do: "kv:global:#{key}"
  defp topic(key, user_id, nil) when is_binary(user_id), do: "kv:user:#{user_id}:#{key}"
  defp topic(key, nil, lobby_id) when is_binary(lobby_id), do: "kv:lobby:#{lobby_id}:#{key}"

  defp topic(key, user_id, lobby_id) when is_binary(user_id) and is_binary(lobby_id),
    do: "kv:user_lobby:#{user_id}:#{lobby_id}:#{key}"

  defp entries_cache_version(:all) do
    Gamend.Cache.get!({:kv, :entries_version, :all}) || 1
  end

  defp entries_cache_version({:user, user_id}) when is_binary(user_id) do
    Gamend.Cache.get!({:kv, :entries_version, {:user, user_id}}) || 1
  end

  defp entries_cache_version({:lobby, lobby_id}) when is_binary(lobby_id) do
    Gamend.Cache.get!({:kv, :entries_version, {:lobby, lobby_id}}) || 1
  end

  defp entries_cache_version({:user_lobby, user_id, lobby_id})
       when is_binary(user_id) and is_binary(lobby_id) do
    Gamend.Cache.get!({:kv, :entries_version, {:user_lobby, user_id, lobby_id}}) || 1
  end

  defp scope_for_cache(nil, nil), do: :all
  defp scope_for_cache(user_id, nil) when is_binary(user_id), do: {:user, user_id}
  defp scope_for_cache(nil, lobby_id) when is_binary(lobby_id), do: {:lobby, lobby_id}

  defp scope_for_cache(user_id, lobby_id) when is_binary(user_id) and is_binary(lobby_id) do
    {:user_lobby, user_id, lobby_id}
  end

  defp invalidate_entries_cache(nil, nil) do
    _ = Gamend.Cache.bump_version({:kv, :entries_version, :all})
    :ok
  end

  defp invalidate_entries_cache(user_id, nil) when is_binary(user_id) do
    _ = Gamend.Cache.bump_version({:kv, :entries_version, :all})
    _ = Gamend.Cache.bump_version({:kv, :entries_version, {:user, user_id}})
    :ok
  end

  defp invalidate_entries_cache(nil, lobby_id) when is_binary(lobby_id) do
    _ = Gamend.Cache.bump_version({:kv, :entries_version, :all})
    _ = Gamend.Cache.bump_version({:kv, :entries_version, {:lobby, lobby_id}})
    :ok
  end

  defp invalidate_entries_cache(user_id, lobby_id)
       when is_binary(user_id) and is_binary(lobby_id) do
    _ = Gamend.Cache.bump_version({:kv, :entries_version, :all})
    _ = Gamend.Cache.bump_version({:kv, :entries_version, {:user, user_id}})
    _ = Gamend.Cache.bump_version({:kv, :entries_version, {:lobby, lobby_id}})

    _ =
      Gamend.Cache.bump_version({:kv, :entries_version, {:user_lobby, user_id, lobby_id}})

    :ok
  end

  @doc """
  Retrieve the value and metadata stored for `key`.

  Pass `user_id: id` or `lobby_id: id` in `opts` to scope the lookup.
  Returns `{:ok, %{value: map(), metadata: map()}}` when found, or `:error` when not present.
  """
  @spec get(String.t()) :: {:ok, payload()} | :error
  @spec get(String.t(), keyword()) :: {:ok, payload()} | :error
  def get(key, opts \\ []) when is_binary(key) and is_list(opts) do
    user_id = Keyword.get(opts, :user_id)
    lobby_id = Keyword.get(opts, :lobby_id)

    case Computed.fetch(key, user_id, lobby_id) do
      :not_computed -> get_stored(key, user_id, lobby_id)
      computed -> computed
    end
  end

  defp get_stored(key, user_id, lobby_id) do
    # A key that is not there is read as often as one that is — a player with
    # no saved curriculum, no quota row yet today — so the absence is cached
    # too. `Gamend.Cache.cached/3` keeps neither when a write evicted the key
    # while the query ran, and caches nothing inside a transaction, whose row
    # may yet be written or rolled back.
    cache_key(key, user_id, lobby_id)
    |> Gamend.Cache.cached([ttl: Gamend.Cache.ttl()], fn ->
      case fetch_entry(key, user_id, lobby_id) do
        nil -> @missing
        %Entry{value: value, metadata: metadata} -> %{value: value, metadata: metadata}
      end
    end)
    |> case do
      %{value: _, metadata: _} = payload -> {:ok, payload}
      _missing -> :error
    end
  end

  @spec put(String.t(), value()) :: {:ok, Entry.t()} | {:error, write_error()}
  @spec put(String.t(), value(), metadata()) :: {:ok, Entry.t()} | {:error, write_error()}
  def put(key, value, metadata \\ %{})
      when is_binary(key) and is_map(value) and is_map(metadata) do
    put(key, value, metadata, [])
  end

  @doc """
  Store `value` with optional `metadata` at `key`.

  When using the 4-arity, supported options include `user_id: id` or `lobby_id: id` to scope
  the entry.
  Returns `{:ok, entry}` on success or `{:error, changeset}` on validation failure.

  The `before_kv_put/2` hook may change the value and metadata, or refuse:
  `{:error, {:hook_rejected, reason}}`. `skip_hooks: true` does not ask it, for a
  hook that writes keys itself.
  """
  @spec put(String.t(), value(), metadata(), write_opts()) ::
          {:ok, Entry.t()} | {:error, write_error()}
  def put(key, value, metadata, opts)
      when is_binary(key) and is_map(value) and is_map(metadata) and is_list(opts) do
    user_id = Keyword.get(opts, :user_id)
    lobby_id = Keyword.get(opts, :lobby_id)

    with {:ok, value, metadata} <-
           run_before_put(key, value, metadata, {user_id, lobby_id}, opts),
         do: write(key, value, metadata, user_id, lobby_id)
  end

  defp run_before_put(key, value, metadata, {user_id, lobby_id}, opts) do
    entry = %{value: value, metadata: metadata, user_id: user_id, lobby_id: lobby_id}

    if Keyword.get(opts, :skip_hooks, false) do
      {:ok, value, metadata}
    else
      case Gamend.Hooks.gate(:before_kv_put, [key, entry]) do
        {:ok, %{"value" => value, "metadata" => metadata}}
        when is_map(value) and is_map(metadata) ->
          {:ok, value, metadata}

        {:ok, _invalid} ->
          {:error, {:hook_rejected, :invalid_entry}}

        {:error, _reason} = refused ->
          refused
      end
    end
  end

  # `create_entry/1` and `update_entry/2`: `changeset` holds the entry as it
  # would be written. An invalid one is not worth asking about.
  defp gate_changeset(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}

  defp gate_changeset(%Ecto.Changeset{} = changeset) do
    %Entry{} = entry = Ecto.Changeset.apply_changes(changeset)
    value = entry.value || %{}
    metadata = entry.metadata || %{}
    scope = {entry.user_id, entry.lobby_id}

    case run_before_put(entry.key, value, metadata, scope, []) do
      # Unchanged: written as the caller sent it.
      {:ok, ^value, ^metadata} ->
        {:ok, changeset}

      {:ok, value, metadata} ->
        {:ok, Entry.changeset(changeset, %{value: value, metadata: metadata})}

      {:error, _reason} = refused ->
        refused
    end
  end

  defp run_before_delete(key, user_id, lobby_id, opts) do
    if Keyword.get(opts, :skip_hooks, false) do
      :ok
    else
      scope = %{user_id: user_id, lobby_id: lobby_id}

      with {:ok, _} <- Gamend.Hooks.gate(:before_kv_delete, [key, scope]), do: :ok
    end
  end

  defp write(key, value, metadata, user_id, lobby_id) do
    now = DateTime.utc_now(:second)

    changeset =
      Entry.changeset(%Entry{}, %{
        key: key,
        user_id: user_id,
        lobby_id: lobby_id,
        value: value,
        metadata: metadata
      })

    try do
      case Repo.insert(changeset,
             on_conflict: [set: [value: value, metadata: metadata, updated_at: now]],
             conflict_target: kv_conflict_target(user_id, lobby_id)
           ) do
        {:ok, entry} ->
          _ = invalidate_entries_cache(user_id, lobby_id)
          _ = evict(key, user_id, lobby_id)
          _ = broadcast_kv_updated(key, user_id, lobby_id, value, metadata)
          {:ok, entry}

        {:error, _} = error ->
          error
      end
    rescue
      e in Ecto.ConstraintError ->
        if Map.get(e, :type) == :foreign_key do
          changeset =
            changeset
            |> Ecto.Changeset.add_error(:user_id, "does not exist")
            |> Ecto.Changeset.add_error(:lobby_id, "does not exist")

          {:error, changeset}
        else
          reraise(e, __STACKTRACE__)
        end
    end
  end

  # Determine the correct partial unique index target based on scope
  defp kv_conflict_target(nil, nil) do
    {:unsafe_fragment, "(key) WHERE user_id IS NULL AND lobby_id IS NULL"}
  end

  defp kv_conflict_target(_user_id, nil) do
    {:unsafe_fragment, "(user_id, key) WHERE user_id IS NOT NULL AND lobby_id IS NULL"}
  end

  defp kv_conflict_target(nil, _lobby_id) do
    {:unsafe_fragment, "(lobby_id, key) WHERE lobby_id IS NOT NULL AND user_id IS NULL"}
  end

  defp kv_conflict_target(_user_id, _lobby_id) do
    {:unsafe_fragment,
     "(user_id, lobby_id, key) WHERE user_id IS NOT NULL AND lobby_id IS NOT NULL"}
  end

  @doc """
  Delete the entry at `key`.

  Pass `user_id: id` or `lobby_id: id` in `opts` to delete a scoped key. Returns `:ok`,
  or `{:error, {:hook_rejected, reason}}` when the `before_kv_delete/2` hook
  refuses. `skip_hooks: true` does not ask it.
  """
  @spec delete(String.t()) :: :ok | {:error, {:hook_rejected, term()}}
  @spec delete(String.t(), write_opts()) :: :ok | {:error, {:hook_rejected, term()}}
  def delete(key, opts \\ []) when is_binary(key) and is_list(opts) do
    user_id = Keyword.get(opts, :user_id)
    lobby_id = Keyword.get(opts, :lobby_id)

    with :ok <- run_before_delete(key, user_id, lobby_id, opts),
         do: remove(key, user_id, lobby_id)
  end

  defp remove(key, user_id, lobby_id) do
    # Evicted after the row is gone, never before: a read landing between an
    # eviction and the delete found the row still there and cached it back,
    # and it was served (and rebuilt from, by a locked read-modify-write) until
    # the TTL. After the delete, a read in flight either put before this
    # eviction, which removes it, or sees the generation move and drops it.
    _ = Repo.delete_all(entry_query(key, user_id, lobby_id))
    _ = evict(key, user_id, lobby_id)
    _ = invalidate_entries_cache(user_id, lobby_id)
    _ = broadcast_kv_deleted(key, user_id, lobby_id)
    :ok
  end

  @doc """
  Delete every entry scoped to a lobby, in one statement: for deleting the lobby.

  The per-entry cache invalidations and `kv_deleted` broadcasts wait for the
  enclosing transaction to commit (`Gamend.AfterCommit`). One `delete/2` per
  entry cost a statement and two cache round-trips each while the caller held
  the lobby's lock. Returns the number of entries deleted.
  """
  @spec delete_lobby_entries(Ecto.UUID.t()) :: non_neg_integer()
  def delete_lobby_entries(lobby_id) when is_binary(lobby_id) do
    scoped = where(Entry, [e], e.lobby_id == ^lobby_id)
    entries = scoped |> select([e], {e.key, e.user_id}) |> Repo.all()
    {count, _} = scoped |> Repo.in_lock_order(:update) |> Repo.delete_all()

    Gamend.AfterCommit.defer(fn ->
      Enum.each(entries, fn {key, user_id} ->
        _ = Gamend.Cache.invalidate(cache_key(key, user_id, lobby_id))
        _ = broadcast_kv_deleted(key, user_id, lobby_id)
      end)

      entries
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.each(&invalidate_entries_cache(&1, lobby_id))
    end)

    count
  end

  @doc """
  Delete every entry a user holds inside one lobby.

  Called when a user stops being a member of a lobby, so per-member lobby state
  (ready flags, loadouts, character picks) does not survive a leave and rejoin.
  Entries scoped to the lobby alone, or to the user alone, are left untouched.

  Returns the number of entries deleted.
  """
  @spec delete_user_lobby_entries(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def delete_user_lobby_entries(user_id, lobby_id)
      when is_binary(user_id) and is_binary(lobby_id) do
    # The per-entry cache is keyed by key name, so the keys must be read before
    # the rows are deleted.
    keys =
      Entry
      |> where([e], e.user_id == ^user_id and e.lobby_id == ^lobby_id)
      |> select([e], e.key)
      |> Repo.all()

    if keys == [] do
      0
    else
      {count, _} =
        Entry
        |> where([e], e.user_id == ^user_id and e.lobby_id == ^lobby_id)
        |> Repo.in_lock_order(:update)
        |> Repo.delete_all()

      Enum.each(keys, fn key ->
        _ = Gamend.Cache.invalidate(cache_key(key, user_id, lobby_id))
        _ = broadcast_kv_deleted(key, user_id, lobby_id)
      end)

      _ = invalidate_entries_cache(user_id, lobby_id)

      count
    end
  end

  @doc """
  List key/value entries with optional pagination and filtering.

  Supported options: `:page`, `:page_size`, `:user_id`, `:lobby_id`, `:global_only`,
  and `:key` (substring filter).
  See `t:list_opts/0` for the expected option types.
  Returns a list of `Entry` structs ordered by most recently updated.

  A page past the first reads every row before it, and `:key` matches
  anywhere in the key, so no index serves it: for a job that walks every
  row of a key family, use `stream_prefix/2`.
  """
  @spec list_entries() :: [Entry.t()]
  @spec list_entries(list_opts()) :: [Entry.t()]
  def list_entries(opts \\ []) when is_list(opts) do
    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 50)
    global_only = Keyword.get(opts, :global_only, false)
    user_id = if(global_only, do: nil, else: Keyword.get(opts, :user_id))
    lobby_id = if(global_only, do: nil, else: Keyword.get(opts, :lobby_id))
    key_filter = normalize_key_filter(Keyword.get(opts, :key))

    version = entries_cache_version(scope_for_cache(user_id, lobby_id))

    cache_key =
      {:kv, :list_entries, version, user_id, lobby_id, global_only, key_filter, page, page_size}

    case Gamend.Cache.get!(cache_key) do
      entries when is_list(entries) ->
        entries

      _ ->
        query =
          from(e in Entry,
            order_by: [desc: e.updated_at, desc: e.id]
          )
          |> Gamend.Query.filter_id(:user_id, user_id)
          |> Gamend.Query.filter_id(:lobby_id, lobby_id)
          |> maybe_filter_global_only(global_only)
          |> maybe_filter_key(key_filter)

        entries =
          Repo.all(
            from(e in query,
              offset: ^((page - 1) * page_size),
              limit: ^page_size
            )
          )

        Gamend.Async.run(fn ->
          _ = Gamend.Cache.put(cache_key, entries, ttl: Gamend.Cache.ttl())
          :ok
        end)

        entries
    end
  end

  @doc """
  Count the number of entries that match the optional filter.

  Accepts the same options as `list_entries/1` (see `t:list_opts/0`). Returns a non-negative integer.
  """
  @spec count_entries() :: non_neg_integer()
  @spec count_entries(list_opts()) :: non_neg_integer()
  def count_entries(opts \\ []) when is_list(opts) do
    global_only = Keyword.get(opts, :global_only, false)
    user_id = if(global_only, do: nil, else: Keyword.get(opts, :user_id))
    lobby_id = if(global_only, do: nil, else: Keyword.get(opts, :lobby_id))
    key_filter = normalize_key_filter(Keyword.get(opts, :key))

    version = entries_cache_version(scope_for_cache(user_id, lobby_id))

    cache_key = {:kv, :count_entries, version, user_id, lobby_id, global_only, key_filter}

    case Gamend.Cache.get!(cache_key) do
      count when is_integer(count) ->
        count

      _ ->
        count =
          Entry
          |> Gamend.Query.filter_id(:user_id, user_id)
          |> Gamend.Query.filter_id(:lobby_id, lobby_id)
          |> maybe_filter_global_only(global_only)
          |> maybe_filter_key(key_filter)
          |> Repo.aggregate(:count)

        Gamend.Async.run(fn ->
          _ = Gamend.Cache.put(cache_key, count, ttl: Gamend.Cache.ttl())
          :ok
        end)

        count
    end
  end

  @doc """
  Fetch an `Entry` by its `id`.
  Returns the `Entry` struct or `nil` if not found.
  """
  @spec get_entry(Ecto.UUID.t()) :: Entry.t() | nil
  def get_entry(id) do
    Repo.get_uuid(Entry, id)
  end

  @doc """
  Create a new `Entry` from `attrs` (expecting `key`, optional `user_id`/`lobby_id`,
  `value`, `metadata`).

  An entry for a user who already holds `max_kv_entries_per_user` is refused
  with `{:error, :too_many_entries}`. `put/4` does not check that cap.

  Returns `{:ok, entry}`, `{:error, changeset}`, or `{:error, {:hook_rejected,
  reason}}` when the `before_kv_put/2` hook refuses.
  """
  @spec create_entry(attrs()) ::
          {:ok, Entry.t()} | {:error, write_error() | :too_many_entries}
  def create_entry(attrs) when is_map(attrs) do
    user_id = attrs[:user_id] || attrs["user_id"]
    changeset = Entry.changeset(%Entry{}, attrs)

    with {:ok, changeset} <- gate_changeset(changeset),
         {:ok, entry} <- insert_within_cap(changeset, user_id) do
      _ = invalidate_entries_cache(entry.user_id, entry.lobby_id)
      _ = evict(entry.key, entry.user_id, entry.lobby_id)
      _ = broadcast_kv_updated(entry)
      {:ok, entry}
    end
  end

  # The cap is a count and then an insert, so it holds only if nothing inserts
  # for the same user in between: counted under a lock keyed on the user, from
  # the database. A count read through the cache (up to its TTL behind) and
  # outside any lock would let creates landing together all pass at one under
  # the cap.
  defp insert_within_cap(changeset, user_id) when is_binary(user_id) and user_id != "" do
    max = Gamend.Limits.get(:max_kv_entries_per_user)

    Gamend.Lock.serialize("kv_user_entries", user_id, fn ->
      held = Entry |> Gamend.Query.filter_id(:user_id, user_id) |> Repo.aggregate(:count)

      if held >= max, do: Repo.rollback(:too_many_entries)

      case insert_entry(changeset) do
        {:ok, entry} -> entry
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp insert_within_cap(changeset, _user_id), do: insert_entry(changeset)

  defp insert_entry(changeset) do
    Repo.insert(changeset)
  rescue
    e in Ecto.ConstraintError ->
      case Map.get(e, :type) do
        :foreign_key ->
          changeset =
            changeset
            |> maybe_add_fk_error(:user_id)
            |> maybe_add_fk_error(:lobby_id)

          {:error, changeset}

        :unique ->
          {:error, Ecto.Changeset.add_error(changeset, :key, "has already been taken")}

        _ ->
          reraise(e, __STACKTRACE__)
      end
  end

  @doc """
  Update an existing entry by `id` with `attrs`.
  Returns `{:ok, entry}`, `{:error, :not_found}` if missing, `{:error, changeset}` on validation
  error, or `{:error, {:hook_rejected, reason}}` when the `before_kv_put/2` hook
  refuses.
  """
  @spec update_entry(Ecto.UUID.t(), attrs()) ::
          {:ok, Entry.t()} | {:error, :not_found | write_error()}
  def update_entry(id, attrs) when is_map(attrs) do
    case Repo.get_uuid(Entry, id) do
      nil ->
        {:error, :not_found}

      %Entry{} = entry ->
        with {:ok, changeset} <- entry |> Entry.changeset(attrs) |> gate_changeset(),
             do: write_update(entry, changeset)
    end
  end

  defp write_update(%Entry{} = entry, changeset) do
    old_cache_key = cache_key(entry.key, entry.user_id, entry.lobby_id)

    try do
      case Repo.update(changeset) do
        {:ok, updated} ->
          if cache_key(updated.key, updated.user_id, updated.lobby_id) != old_cache_key do
            _ = Gamend.Cache.invalidate(old_cache_key)
          end

          _ = invalidate_entries_cache(entry.user_id, entry.lobby_id)
          _ = invalidate_entries_cache(updated.user_id, updated.lobby_id)
          _ = evict(updated.key, updated.user_id, updated.lobby_id)

          if cache_key(updated.key, updated.user_id, updated.lobby_id) != old_cache_key do
            _ = broadcast_kv_deleted(entry.key, entry.user_id, entry.lobby_id)
          end

          _ = broadcast_kv_updated(updated)
          {:ok, updated}

        {:error, %Ecto.Changeset{} = changeset} ->
          {:error, changeset}
      end
    rescue
      e in Ecto.ConstraintError ->
        cond do
          Map.get(e, :type) == :foreign_key ->
            changeset =
              changeset
              |> maybe_add_fk_error(:user_id)
              |> maybe_add_fk_error(:lobby_id)

            {:error, changeset}

          Map.get(e, :type) in [:unique, :unique_constraint] ->
            {:error, Ecto.Changeset.add_error(changeset, :key, "has already been taken")}

          true ->
            reraise(e, __STACKTRACE__)
        end
    end
  end

  @doc """
  Delete an entry by its `id`.

  Returns `:ok` whether or not the entry existed, or `{:error, {:hook_rejected,
  reason}}` when the `before_kv_delete/2` hook refuses.
  """
  @spec delete_entry(Ecto.UUID.t()) :: :ok | {:error, {:hook_rejected, term()}}
  def delete_entry(id) do
    case Repo.get_uuid(Entry, id) do
      nil ->
        :ok

      %Entry{} = entry ->
        with :ok <- run_before_delete(entry.key, entry.user_id, entry.lobby_id, []),
             do: remove_entry(entry)
    end
  end

  defp remove_entry(%Entry{} = entry) do
    # After the delete, as `delete/2` does.
    _ = Repo.delete(entry)
    _ = evict(entry.key, entry.user_id, entry.lobby_id)
    _ = invalidate_entries_cache(entry.user_id, entry.lobby_id)
    _ = broadcast_kv_deleted(entry.key, entry.user_id, entry.lobby_id)
    :ok
  end

  @doc """
  Delete every entry whose key starts with `prefix` and that has not been
  written for `days` days, in batches of `batch` (default 500), and answer
  how many went. For a key family that is history — one row per day, say —
  which nothing else ever trims. Hand it to the retention sweep with
  `Gamend.Retention.register_kv_prefix/3` rather than calling it directly.

  The prefix is matched literally (`%` and `_` in it are not wildcards). An
  empty prefix or a window of `0` deletes nothing. Each deleted row's
  cache and its scope's listing are invalidated, as `delete/2` does.
  """
  @spec prune_prefix(String.t(), pos_integer(), keyword()) :: non_neg_integer()
  def prune_prefix(prefix, days, opts \\ [])

  def prune_prefix(prefix, days, opts)
      when is_binary(prefix) and prefix != "" and is_integer(days) and days > 0 do
    cutoff = DateTime.add(DateTime.utc_now(), -days * 86_400, :second)
    pattern = Repo.escape_like(prefix) <> "%"
    prune_batches(pattern, cutoff, Keyword.get(opts, :batch, 500), 0)
  end

  def prune_prefix(_prefix, _days, _opts), do: 0

  @doc """
  Every entry whose key starts with `prefix`, as a lazy stream in id order:
  for a job that walks one key family across every player (a migration, an
  hourly reminder, a boot sweep).

  Each query reads `:batch` rows (default 1,000) after the last id the one
  before it read, so the walk is one pass over the primary key however big
  the table is, and rows deleted or rewritten behind it do not shift what
  is still to come. Ids are UUIDv7, so a row inserted during the walk is
  newer than any read and comes up at the end. `list_entries/1` is the
  admin page's search, a substring newest first by page: walking a key
  family with it reads the whole table once per page.

  The prefix is matched literally and case-sensitively (`%` and `_` in it
  are not wildcards). Options:

    * `:scope` — `:user` (a user's own rows, no lobby), `:lobby`,
      `:user_lobby`, `:global`, or `:all` (the default);
    * `:updated_since` — only rows written at or after this `DateTime`;
    * `:batch` — rows a query.

  Rows come from the database, never the cache. Each batch is its own
  query, so run a long walk outside a transaction.
  """
  @spec stream_prefix(String.t(), keyword()) :: Enumerable.t()
  def stream_prefix(prefix, opts \\ []) when is_binary(prefix) and is_list(opts) do
    batch = Keyword.get(opts, :batch, 1_000)

    # The planner walks the primary key and filters while matches are
    # dense, and reads a sparse family through the key index (a C
    # collation) or one sequential scan: never a scan per batch. Not
    # `key >= prefix`: outside the C collation the order is not by bytes.
    query =
      from(e in Entry,
        where: fragment("? LIKE ? ESCAPE '\\'", e.key, ^(Repo.escape_like(prefix) <> "%")),
        order_by: e.id,
        limit: ^batch
      )
      |> filter_scope(Keyword.get(opts, :scope, :all))
      |> filter_updated_since(Keyword.get(opts, :updated_since))

    nil
    |> Stream.unfold(fn
      :done ->
        nil

      after_id ->
        page = if after_id, do: where(query, [e], e.id > ^after_id), else: query

        case Repo.all(page) do
          [] -> nil
          rows when length(rows) < batch -> {rows, :done}
          rows -> {rows, List.last(rows).id}
        end
    end)
    # SQLite's LIKE ignores ASCII case.
    |> Stream.flat_map(fn rows -> Enum.filter(rows, &String.starts_with?(&1.key, prefix)) end)
  end

  defp filter_scope(query, :all), do: query

  defp filter_scope(query, :global),
    do: where(query, [e], is_nil(e.user_id) and is_nil(e.lobby_id))

  defp filter_scope(query, :user),
    do: where(query, [e], not is_nil(e.user_id) and is_nil(e.lobby_id))

  defp filter_scope(query, :lobby),
    do: where(query, [e], is_nil(e.user_id) and not is_nil(e.lobby_id))

  defp filter_scope(query, :user_lobby),
    do: where(query, [e], not is_nil(e.user_id) and not is_nil(e.lobby_id))

  defp filter_updated_since(query, nil), do: query

  defp filter_updated_since(query, %DateTime{} = since),
    do: where(query, [e], e.updated_at >= ^DateTime.truncate(since, :second))

  defp prune_batches(pattern, cutoff, batch, deleted) do
    rows =
      Repo.all(
        from(e in Entry,
          where: fragment("? LIKE ? ESCAPE '\\'", e.key, ^pattern) and e.updated_at < ^cutoff,
          select: {e.id, e.key, e.user_id, e.lobby_id},
          limit: ^batch
        )
      )

    case rows do
      [] ->
        deleted

      rows ->
        ids = Enum.map(rows, &elem(&1, 0))

        {count, _} =
          Repo.delete_all_giving_way(from(e in Entry, where: e.id in ^ids))

        for {_id, key, user_id, lobby_id} <- rows do
          _ = Gamend.Cache.invalidate(cache_key(key, user_id, lobby_id))
        end

        rows
        |> Enum.map(fn {_id, _key, user_id, lobby_id} -> {user_id, lobby_id} end)
        |> Enum.uniq()
        |> Enum.each(fn {user_id, lobby_id} -> invalidate_entries_cache(user_id, lobby_id) end)

        if length(rows) < batch,
          do: deleted + count,
          else: prune_batches(pattern, cutoff, batch, deleted + count)
    end
  end

  defp broadcast_kv_updated(%Entry{} = entry) do
    broadcast_kv_updated(entry.key, entry.user_id, entry.lobby_id, entry.value, entry.metadata)
  end

  defp broadcast_kv_updated(key, user_id, lobby_id, value, metadata) do
    result =
      Gamend.Broadcast.publish(
        topic(key, user_id, lobby_id),
        {:kv_updated,
         %{
           key: key,
           user_id: user_id,
           lobby_id: lobby_id,
           data: value,
           metadata: metadata || %{}
         }}
      )

    stale_dependents(key, user_id, lobby_id)
    result
  end

  defp broadcast_kv_deleted(key, user_id, lobby_id) do
    result =
      Gamend.Broadcast.publish(
        topic(key, user_id, lobby_id),
        {:kv_deleted, %{key: key, user_id: user_id, lobby_id: lobby_id}}
      )

    stale_dependents(key, user_id, lobby_id)
    result
  end

  @doc """
  Say that the computed row `key` (`Gamend.KV.Computed`) moved in a scope, for
  what it depends on outside the store: its subscribers hear `{:kv_stale,
  %{key, user_id, lobby_id}}` and read it again. So do those of each computed
  row worked out from it (a `from` that names it: a row in the reader's
  language names `"preferences"`). Nothing for a stored key.

  Inside a transaction it is said once the transaction commits, so a reader
  it wakes sees what was written.
  """
  @spec refresh(String.t(), keyword()) :: :ok
  def refresh(key, opts \\ []) when is_binary(key) and is_list(opts) do
    user_id = Keyword.get(opts, :user_id)
    lobby_id = Keyword.get(opts, :lobby_id)

    if Computed.computed?(key) do
      publish_stale(key, user_id, lobby_id)
      stale_dependents(key, user_id, lobby_id)
    end

    :ok
  end

  # A stored row moved: so did every computed row worked out from it.
  defp stale_dependents(key, user_id, lobby_id) do
    Enum.each(Computed.dependents(key), &publish_stale(&1, user_id, lobby_id))
  end

  # Once the transaction it is said in commits (now, with none): a reader it
  # wakes before then would read the row as it was.
  defp publish_stale(key, user_id, lobby_id) do
    Gamend.AfterCommit.defer(fn ->
      Gamend.Broadcast.publish(
        topic(key, user_id, lobby_id),
        {:kv_stale, %{key: key, user_id: user_id, lobby_id: lobby_id}}
      )
    end)
  end

  defp cache_key(key, nil, nil), do: {:kv, :global, key}
  defp cache_key(key, user_id, nil), do: {:kv, :user, user_id, key}
  defp cache_key(key, nil, lobby_id), do: {:kv, :lobby, lobby_id, key}
  defp cache_key(key, user_id, lobby_id), do: {:kv, :user_lobby, user_id, lobby_id, key}

  # Evicts the key everywhere, now and again once an open transaction commits.
  # The writer does not cache what it wrote: two writes can reach the cache in
  # the opposite order to the database, leaving the older value cached until
  # the TTL. The next read caches the row as it is (`get/2`).
  defp evict(key, user_id, lobby_id) do
    _ = Gamend.Cache.invalidate(cache_key(key, user_id, lobby_id))
    :ok
  end

  defp fetch_entry(key, user_id, lobby_id) do
    Repo.one(entry_query(key, user_id, lobby_id))
  end

  defp entry_query(key, nil, nil) do
    from(e in Entry, where: e.key == ^key and is_nil(e.user_id) and is_nil(e.lobby_id))
  end

  defp entry_query(key, user_id, nil) do
    from(e in Entry, where: e.key == ^key and e.user_id == ^user_id)
  end

  defp entry_query(key, nil, lobby_id) do
    from(e in Entry, where: e.key == ^key and e.lobby_id == ^lobby_id)
  end

  defp entry_query(key, user_id, lobby_id) do
    from(e in Entry, where: e.key == ^key and e.user_id == ^user_id and e.lobby_id == ^lobby_id)
  end

  defp maybe_filter_global_only(query, true) do
    from(e in query, where: is_nil(e.user_id) and is_nil(e.lobby_id))
  end

  defp maybe_filter_global_only(query, _false), do: query

  defp maybe_filter_key(query, nil), do: query

  defp maybe_filter_key(query, key_filter) when is_binary(key_filter) do
    pattern = "%#{Repo.escape_like(key_filter)}%"

    from(e in query,
      where: fragment("lower(?) LIKE ? ESCAPE '\\'", e.key, ^pattern)
    )
  end

  defp normalize_key_filter(nil), do: nil

  defp normalize_key_filter(key_filter) when is_binary(key_filter) do
    key_filter = String.trim(key_filter)
    if key_filter == "", do: nil, else: String.downcase(key_filter)
  end

  defp maybe_add_fk_error(%Ecto.Changeset{} = changeset, field) do
    if Ecto.Changeset.get_field(changeset, field) do
      Ecto.Changeset.add_error(changeset, field, "does not exist")
    else
      changeset
    end
  end
end
