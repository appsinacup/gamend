# `Gamend.KV`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/kv.ex#L1)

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

# `attrs`

```elixir
@type attrs() :: %{
  :key =&gt; String.t(),
  optional(:user_id) =&gt; String.t(),
  optional(:lobby_id) =&gt; String.t(),
  :value =&gt; value(),
  optional(:metadata) =&gt; metadata()
}
```

Attributes used when creating or updating entries.

Expected keys (atom keys recommended):
- `:key` — the entry key (`String.t()`)
  - `:user_id` — optional user id (`String.t()`)
  - `:lobby_id` — optional lobby id (`String.t()`)
- `:value` — the stored value (`value()`)
- `:metadata` — optional metadata (`metadata()`)

# `list_opts`

```elixir
@type list_opts() :: [
  page: pos_integer(),
  page_size: pos_integer(),
  user_id: Ecto.UUID.t(),
  lobby_id: Ecto.UUID.t(),
  global_only: boolean(),
  key: String.t()
]
```

Options accepted by `list_entries/1` and `count_entries/1`.

Keys (all optional):
- `:page` — page number (`pos_integer()`, defaults to `1`)
- `:page_size` — page size (`pos_integer()`, defaults to `50`)
- `:user_id` — filter by user id (`Ecto.UUID.t()`)
- `:lobby_id` — filter by lobby id (`Ecto.UUID.t()`)
- `:global_only` — when true, only return global entries (where `user_id` and `lobby_id` are `nil`) (`boolean()`)
- `:key` — substring filter (`String.t()`)

# `metadata`

```elixir
@type metadata() :: map()
```

Metadata stored alongside a value. Typically a small map with auxiliary fields.

# `payload`

```elixir
@type payload() :: %{value: value(), metadata: metadata()}
```

Payload returned by `get/1` and `get/2`.

# `value`

```elixir
@type value() :: map()
```

Value stored for a key. This is an arbitrary map and should contain JSON-serializable data.

# `write_error`

```elixir
@type write_error() :: Ecto.Changeset.t() | {:hook_rejected, term()}
```

Why a write failed: an invalid entry, or the game's hook refused it.

# `write_opts`

```elixir
@type write_opts() :: [
  user_id: Ecto.UUID.t() | nil,
  lobby_id: Ecto.UUID.t() | nil,
  skip_hooks: boolean()
]
```

Options of `put/4` and `delete/2`: the key's scope, and `:skip_hooks`.

# `announce`

```elixir
@spec announce(String.t(), term(), keyword()) :: :ok | {:error, term()}
```

`data` heard as `key`'s new value by its subscribers (`subscribe/2`, a
client's `kv:subscribe`), a `kv_updated` with nothing written: for a row a
writer holds in memory and writes later. `opts`: `:user_id`, `:lobby_id`.

# `count_entries`

```elixir
@spec count_entries(list_opts()) :: non_neg_integer()
```

Count the number of entries that match the optional filter.

Accepts the same options as `list_entries/1` (see `t:list_opts/0`). Returns a non-negative integer.

# `create_entry`

```elixir
@spec create_entry(attrs()) ::
  {:ok, Gamend.KV.Entry.t()} | {:error, write_error() | :too_many_entries}
```

Create a new `Entry` from `attrs` (expecting `key`, optional `user_id`/`lobby_id`,
`value`, `metadata`).

An entry for a user who already holds `max_kv_entries_per_user` is refused
with `{:error, :too_many_entries}`. `put/4` does not check that cap.

Returns `{:ok, entry}`, `{:error, changeset}`, or `{:error, {:hook_rejected,
reason}}` when the `before_kv_put/2` hook refuses.

# `delete`

```elixir
@spec delete(String.t(), write_opts()) :: :ok | {:error, {:hook_rejected, term()}}
```

Delete the entry at `key`.

Pass `user_id: id` or `lobby_id: id` in `opts` to delete a scoped key. Returns `:ok`,
or `{:error, {:hook_rejected, reason}}` when the `before_kv_delete/2` hook
refuses. `skip_hooks: true` does not ask it.

# `delete_entry`

```elixir
@spec delete_entry(Ecto.UUID.t()) :: :ok | {:error, {:hook_rejected, term()}}
```

Delete an entry by its `id`.

Returns `:ok` whether or not the entry existed, or `{:error, {:hook_rejected,
reason}}` when the `before_kv_delete/2` hook refuses.

# `delete_lobby_entries`

```elixir
@spec delete_lobby_entries(Ecto.UUID.t()) :: non_neg_integer()
```

Delete every entry scoped to a lobby, in one statement: for deleting the lobby.

The per-entry cache invalidations and `kv_deleted` broadcasts wait for the
enclosing transaction to commit (`Gamend.AfterCommit`). One `delete/2` per
entry cost a statement and two cache round-trips each while the caller held
the lobby's lock. Returns the number of entries deleted.

# `delete_user_lobby_entries`

```elixir
@spec delete_user_lobby_entries(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
```

Delete every entry a user holds inside one lobby.

Called when a user stops being a member of a lobby, so per-member lobby state
(ready flags, loadouts, character picks) does not survive a leave and rejoin.
Entries scoped to the lobby alone, or to the user alone, are left untouched.

Returns the number of entries deleted.

# `get`

```elixir
@spec get(String.t(), keyword()) :: {:ok, payload()} | :error
```

Retrieve the value and metadata stored for `key`.

Pass `user_id: id` or `lobby_id: id` in `opts` to scope the lookup.
Returns `{:ok, %{value: map(), metadata: map()}}` when found, or `:error` when not present.

# `get_entry`

```elixir
@spec get_entry(Ecto.UUID.t()) :: Gamend.KV.Entry.t() | nil
```

Fetch an `Entry` by its `id`.
Returns the `Entry` struct or `nil` if not found.

# `list_entries`

```elixir
@spec list_entries(list_opts()) :: [Gamend.KV.Entry.t()]
```

List key/value entries with optional pagination and filtering.

Supported options: `:page`, `:page_size`, `:user_id`, `:lobby_id`, `:global_only`,
and `:key` (substring filter).
See `t:list_opts/0` for the expected option types.
Returns a list of `Entry` structs ordered by most recently updated.

A page past the first reads every row before it, and `:key` matches
anywhere in the key, so no index serves it: for a job that walks every
row of a key family, use `stream_prefix/2`.

# `prune_prefix`

```elixir
@spec prune_prefix(String.t(), pos_integer(), keyword()) :: non_neg_integer()
```

Delete every entry whose key starts with `prefix` and that has not been
written for `days` days, in batches of `batch` (default 500), and answer
how many went. For a key family that is history — one row per day, say —
which nothing else ever trims. Hand it to the retention sweep with
`Gamend.Retention.register_kv_prefix/3` rather than calling it directly.

The prefix is matched literally (`%` and `_` in it are not wildcards). An
empty prefix or a window of `0` deletes nothing. Each deleted row's
cache and its scope's listing are invalidated, as `delete/2` does.

# `put`

```elixir
@spec put(String.t(), value(), metadata()) ::
  {:ok, Gamend.KV.Entry.t()} | {:error, write_error()}
```

# `put`

```elixir
@spec put(String.t(), value(), metadata(), write_opts()) ::
  {:ok, Gamend.KV.Entry.t()} | {:error, write_error()}
```

Store `value` with optional `metadata` at `key`.

When using the 4-arity, supported options include `user_id: id` or `lobby_id: id` to scope
the entry.
Returns `{:ok, entry}` on success or `{:error, changeset}` on validation failure.

The `before_kv_put/2` hook may change the value and metadata, or refuse:
`{:error, {:hook_rejected, reason}}`. `skip_hooks: true` does not ask it, for a
hook that writes keys itself.

# `read_allowed?`

```elixir
@spec read_allowed?(
  atom(),
  Gamend.Accounts.User.t() | nil,
  String.t() | nil,
  String.t() | nil
) ::
  boolean()
```

Whether `caller` may read an entry under `access` (what `before_kv_get/2`
answered), for the entry of `user_id` / `lobby_id`. The one rule for the
REST read and the socket's `kv:subscribe` / `kv:subscribe_many`.

# `refresh`

```elixir
@spec refresh(String.t(), keyword()) :: :ok
```

Say that the computed row `key` (`Gamend.KV.Computed`) moved in a scope, for
what it depends on outside the store: its subscribers hear `{:kv_stale,
%{key, user_id, lobby_id}}` and read it again. So do those of each computed
row worked out from it (a `from` that names it: a row in the reader's
language names `"preferences"`). Nothing for a stored key.

Inside a transaction it is said once the transaction commits, so a reader
it wakes sees what was written.

# `stream_prefix`

```elixir
@spec stream_prefix(String.t(), keyword()) :: Enumerable.t()
```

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

# `subscribe`

```elixir
@spec subscribe(String.t(), keyword()) :: :ok | {:error, term()}
```

Subscribe the current process to changes for a specific key/scope. A part
of a computed family (`word_pools:fr`) hears its own moves here; a move of
every part is the family's (`subscribe_family/2`).

# `subscribe_family`

```elixir
@spec subscribe_family(String.t(), keyword()) :: :ok | {:error, term()}
```

Subscribe the current process to the moves of every part of the computed
family `family` (`"word_pools:*"`, `Gamend.KV.Computed`) in a scope: a
`from` key with no `*` written, or `refresh/2` of the family, arrives as
`{:kv_stale, %{key: "word_pools:*", ...}}`, for the subscriber to read
again each part it holds. Once however many times it is asked; the user
channel does it for the parts a client subscribes to.

# `unsubscribe`

```elixir
@spec unsubscribe(String.t(), keyword()) :: :ok | {:error, term()}
```

Unsubscribe the current process from changes for a specific key/scope.

# `unsubscribe_family`

```elixir
@spec unsubscribe_family(String.t(), keyword()) :: :ok
```

Undo `subscribe_family/2`.

# `update_entry`

```elixir
@spec update_entry(Ecto.UUID.t(), attrs()) ::
  {:ok, Gamend.KV.Entry.t()} | {:error, :not_found | write_error()}
```

Update an existing entry by `id` with `attrs`.
Returns `{:ok, entry}`, `{:error, :not_found}` if missing, `{:error, changeset}` on validation
error, or `{:error, {:hook_rejected, reason}}` when the `before_kv_put/2` hook
refuses.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
