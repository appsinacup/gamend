defmodule Gamend.KV do
  @moduledoc ~S"""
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


  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @type write_error() :: Ecto.Changeset.t() | {:hook_rejected, term()}
  @type write_opts() :: [
          user_id: Ecto.UUID.t() | nil,
          lobby_id: Ecto.UUID.t() | nil,
          skip_hooks: boolean()
        ]
  @type list_opts() :: [
          page: pos_integer(),
          page_size: pos_integer(),
          user_id: Ecto.UUID.t(),
          lobby_id: Ecto.UUID.t(),
          global_only: boolean(),
          key: String.t()
        ]
  @type attrs() :: %{
          :key => String.t(),
          optional(:user_id) => String.t(),
          optional(:lobby_id) => String.t(),
          :value => value(),
          optional(:metadata) => metadata()
        }
  @type payload() :: %{value: value(), metadata: metadata()}
  @type metadata() :: map()
  @type value() :: map()

  @doc ~S"""
    `data` heard as `key`'s new value by its subscribers (`subscribe/2`, a
    client's `kv:subscribe`), a `kv_updated` with nothing written: for a row a
    writer holds in memory and writes later. `opts`: `:user_id`, `:lobby_id`.
    
  """
  @spec announce(String.t(), term(), keyword()) :: :ok | {:error, term()}
  def announce(_key, _data, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.announce/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count the number of entries that match the optional filter.
    
    Accepts the same options as `list_entries/1` (see `t:list_opts/0`). Returns a non-negative integer.
    
  """
  @spec count_entries() :: non_neg_integer()
  def count_entries() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.KV.count_entries/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count the number of entries that match the optional filter.
    
    Accepts the same options as `list_entries/1` (see `t:list_opts/0`). Returns a non-negative integer.
    
  """
  @spec count_entries(list_opts()) :: non_neg_integer()
  def count_entries(_opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.KV.count_entries/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Create a new `Entry` from `attrs` (expecting `key`, optional `user_id`/`lobby_id`,
    `value`, `metadata`).
    
    An entry for a user who already holds `max_kv_entries_per_user` is refused
    with `{:error, :too_many_entries}`. `put/4` does not check that cap.
    
    Returns `{:ok, entry}`, `{:error, changeset}`, or `{:error, {:hook_rejected,
    reason}}` when the `before_kv_put/2` hook refuses.
    
  """
  @spec create_entry(attrs()) ::
          {:ok, Gamend.KV.Entry.t()} | {:error, write_error() | :too_many_entries}
  def create_entry(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.KV.create_entry/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete the entry at `key`.
    
    Pass `user_id: id` or `lobby_id: id` in `opts` to delete a scoped key. Returns `:ok`,
    or `{:error, {:hook_rejected, reason}}` when the `before_kv_delete/2` hook
    refuses. `skip_hooks: true` does not ask it.
    
  """
  @spec delete(String.t()) :: :ok | {:error, {:hook_rejected, term()}}
  def delete(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.delete/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete the entry at `key`.
    
    Pass `user_id: id` or `lobby_id: id` in `opts` to delete a scoped key. Returns `:ok`,
    or `{:error, {:hook_rejected, reason}}` when the `before_kv_delete/2` hook
    refuses. `skip_hooks: true` does not ask it.
    
  """
  @spec delete(String.t(), write_opts()) :: :ok | {:error, {:hook_rejected, term()}}
  def delete(_key, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.delete/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete an entry by its `id`.
    
    Returns `:ok` whether or not the entry existed, or `{:error, {:hook_rejected,
    reason}}` when the `before_kv_delete/2` hook refuses.
    
  """
  @spec delete_entry(Ecto.UUID.t()) :: :ok | {:error, {:hook_rejected, term()}}
  def delete_entry(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.delete_entry/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete every entry scoped to a lobby, in one statement: for deleting the lobby.
    
    The per-entry cache invalidations and `kv_deleted` broadcasts wait for the
    enclosing transaction to commit (`Gamend.AfterCommit`). One `delete/2` per
    entry cost a statement and two cache round-trips each while the caller held
    the lobby's lock. Returns the number of entries deleted.
    
  """
  @spec delete_lobby_entries(Ecto.UUID.t()) :: non_neg_integer()
  def delete_lobby_entries(_lobby_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.KV.delete_lobby_entries/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete every entry a user holds inside one lobby.
    
    Called when a user stops being a member of a lobby, so per-member lobby state
    (ready flags, loadouts, character picks) does not survive a leave and rejoin.
    Entries scoped to the lobby alone, or to the user alone, are left untouched.
    
    Returns the number of entries deleted.
    
  """
  @spec delete_user_lobby_entries(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def delete_user_lobby_entries(_user_id, _lobby_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.KV.delete_user_lobby_entries/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Retrieve the value and metadata stored for `key`.
    
    Pass `user_id: id` or `lobby_id: id` in `opts` to scope the lookup.
    Returns `{:ok, %{value: map(), metadata: map()}}` when found, or `:error` when not present.
    
  """
  @spec get(String.t()) :: {:ok, payload()} | :error
  def get(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: :error,
          else: {:ok, %{value: %{}, metadata: %{}}}

      _ ->
        raise "Gamend.KV.get/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Retrieve the value and metadata stored for `key`.
    
    Pass `user_id: id` or `lobby_id: id` in `opts` to scope the lookup.
    Returns `{:ok, %{value: map(), metadata: map()}}` when found, or `:error` when not present.
    
  """
  @spec get(
          String.t(),
          keyword()
        ) :: {:ok, payload()} | :error
  def get(_key, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: :error,
          else: {:ok, %{value: %{}, metadata: %{}}}

      _ ->
        raise "Gamend.KV.get/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Fetch an `Entry` by its `id`.
    Returns the `Entry` struct or `nil` if not found.
    
  """
  @spec get_entry(Ecto.UUID.t()) :: Gamend.KV.Entry.t() | nil
  def get_entry(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.KV.get_entry/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    List key/value entries with optional pagination and filtering.
    
    Supported options: `:page`, `:page_size`, `:user_id`, `:lobby_id`, `:global_only`,
    and `:key` (substring filter).
    See `t:list_opts/0` for the expected option types.
    Returns a list of `Entry` structs ordered by most recently updated.
    
    A page past the first reads every row before it, and `:key` matches
    anywhere in the key, so no index serves it: for a job that walks every
    row of a key family, use `stream_prefix/2`.
    
  """
  @spec list_entries() :: [Gamend.KV.Entry.t()]
  def list_entries() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.KV.list_entries/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    List key/value entries with optional pagination and filtering.
    
    Supported options: `:page`, `:page_size`, `:user_id`, `:lobby_id`, `:global_only`,
    and `:key` (substring filter).
    See `t:list_opts/0` for the expected option types.
    Returns a list of `Entry` structs ordered by most recently updated.
    
    A page past the first reads every row before it, and `:key` matches
    anywhere in the key, so no index serves it: for a job that walks every
    row of a key family, use `stream_prefix/2`.
    
  """
  @spec list_entries(list_opts()) :: [Gamend.KV.Entry.t()]
  def list_entries(_opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.KV.list_entries/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
  def prune_prefix(_prefix, _days, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.KV.prune_prefix/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Store `value` with optional `metadata` at `key`.
    
    When using the 4-arity, supported options include `user_id: id` or `lobby_id: id` to scope
    the entry.
    Returns `{:ok, entry}` on success or `{:error, changeset}` on validation failure.
    
    The `before_kv_put/2` hook may change the value and metadata, or refuse:
    `{:error, {:hook_rejected, reason}}`. `skip_hooks: true` does not ask it, for a
    hook that writes keys itself.
    
  """
  @spec put(String.t(), value()) :: {:ok, Gamend.KV.Entry.t()} | {:error, write_error()}
  def put(_key, _value) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.KV.put/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec put(String.t(), value(), metadata()) ::
          {:ok, Gamend.KV.Entry.t()} | {:error, write_error()}
  def put(_key, _value, _metadata) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.KV.put/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Store `value` with optional `metadata` at `key`.
    
    When using the 4-arity, supported options include `user_id: id` or `lobby_id: id` to scope
    the entry.
    Returns `{:ok, entry}` on success or `{:error, changeset}` on validation failure.
    
    The `before_kv_put/2` hook may change the value and metadata, or refuse:
    `{:error, {:hook_rejected, reason}}`. `skip_hooks: true` does not ask it, for a
    hook that writes keys itself.
    
  """
  @spec put(String.t(), value(), metadata(), write_opts()) ::
          {:ok, Gamend.KV.Entry.t()} | {:error, write_error()}
  def put(_key, _value, _metadata, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.KV.put/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `caller` may read an entry under `access` (what `before_kv_get/2`
    answered), for the entry of `user_id` / `lobby_id`. The one rule for the
    REST read and the socket's `kv:subscribe` / `kv:subscribe_many`.
    
  """
  @spec read_allowed?(atom(), Gamend.Accounts.User.t() | nil, String.t() | nil, String.t() | nil) ::
          boolean()
  def read_allowed?(_arg1, _caller, _user_id, _lobby_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.KV.read_allowed?/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Say that the computed row `key` (`Gamend.KV.Computed`) moved in a scope, for
    what it depends on outside the store: its subscribers hear `{:kv_stale,
    %{key, user_id, lobby_id}}` and read it again. So do those of each computed
    row worked out from it (a `from` that names it: a row in the reader's
    language names `"preferences"`). Nothing for a stored key.
    
    Inside a transaction it is said once the transaction commits, so a reader
    it wakes sees what was written.
    
  """
  @spec refresh(
          String.t(),
          keyword()
        ) :: :ok
  def refresh(_key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.KV.refresh/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
  @spec stream_prefix(
          String.t(),
          keyword()
        ) :: Enumerable.t()
  def stream_prefix(_prefix, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.KV.stream_prefix/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Subscribe the current process to changes for a specific key/scope. A part
    of a computed family (`word_pools:fr`) hears its own moves here; a move of
    every part is the family's (`subscribe_family/2`).
    
  """
  @spec subscribe(
          String.t(),
          keyword()
        ) :: :ok | {:error, term()}
  def subscribe(_key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.subscribe/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Subscribe the current process to the moves of every part of the computed
    family `family` (`"word_pools:*"`, `Gamend.KV.Computed`) in a scope: a
    `from` key with no `*` written, or `refresh/2` of the family, arrives as
    `{:kv_stale, %{key: "word_pools:*", ...}}`, for the subscriber to read
    again each part it holds. Once however many times it is asked; the user
    channel does it for the parts a client subscribes to.
    
  """
  @spec subscribe_family(
          String.t(),
          keyword()
        ) :: :ok | {:error, term()}
  def subscribe_family(_family, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.subscribe_family/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Unsubscribe the current process from changes for a specific key/scope.
    
  """
  @spec unsubscribe(
          String.t(),
          keyword()
        ) :: :ok | {:error, term()}
  def unsubscribe(_key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.KV.unsubscribe/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Undo `subscribe_family/2`.
  """
  @spec unsubscribe_family(
          String.t(),
          keyword()
        ) :: :ok
  def unsubscribe_family(_family, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.KV.unsubscribe_family/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Update an existing entry by `id` with `attrs`.
    Returns `{:ok, entry}`, `{:error, :not_found}` if missing, `{:error, changeset}` on validation
    error, or `{:error, {:hook_rejected, reason}}` when the `before_kv_put/2` hook
    refuses.
    
  """
  @spec update_entry(Ecto.UUID.t(), attrs()) ::
          {:ok, Gamend.KV.Entry.t()} | {:error, :not_found | write_error()}
  def update_entry(_id, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.KV.update_entry/2 is a stub - only available at runtime on Gamend"
    end
  end
end
