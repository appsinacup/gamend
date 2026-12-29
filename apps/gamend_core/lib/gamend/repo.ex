defmodule Gamend.Repo do
  # The adapter must be present at compile time for Ecto.Repo's supervisor
  # initialization. Read the adapter from the application configuration
  # (config/config.exs and environment-specific files). This keeps the
  # logic out of the module and avoids reading System.env directly here.

  # Use compile-time access so the adapter selection is fixed at compile time
  # and picked up from the config files.
  #
  # Scoped to the :adapter sub-key rather than the whole Gamend.Repo entry.
  # `Application.compile_env/3` records what it reads and a release re-checks it
  # at boot, aborting when the runtime value differs — and the whole entry
  # always differs, because runtime.exs is what fills in :database, :pool_size
  # and the rest. Only the adapter has to be fixed at compile time, so only the
  # adapter is what we depend on.
  @adapter Application.compile_env(:gamend_core, [__MODULE__, :adapter], Ecto.Adapters.SQLite3)

  use Ecto.Repo,
    otp_app: :gamend_core,
    adapter: @adapter

  require Ecto.Query

  # All tables use UUID (v7) primary/foreign keys — see Gamend.UUIDv7.
  # Set here (not only in config files) so host repos that configure the Repo
  # themselves still get binary_id migrations. `null: false` because SQLite
  # stores a null text primary key and Postgres refuses it: a row written
  # with no id passed dev and the tests, then failed in production.
  @impl true
  def init(_type, config) do
    {:ok,
     config
     |> Keyword.put_new(:migration_primary_key, name: :id, type: :binary_id, null: false)
     |> Keyword.put_new(:migration_foreign_key, type: :binary_id)}
  end

  @doc """
  Run `fun` in a transaction whose commit is on disk before it returns.

  `db.postgres_synchronous_commit` is an app-wide durability choice, and `off`
  is a reasonable one for game data: an OS crash loses a few hundred
  milliseconds of commits, nothing is corrupted, and a player re-earns a
  little progress. That trade is wrong for money — a purchase the provider has
  already charged for must not be the thing that disappears.

  `SET LOCAL` raises `synchronous_commit` back to `on` for this transaction
  only, so payments stay durable whatever the global setting is, and every
  other write keeps the faster commit. It costs one fsync per payment, which
  is not a path that needs throughput.

  A no-op on SQLite: durability there is `db.sqlite_synchronous`, a
  connection-wide pragma with no per-transaction override.
  """
  @spec durable_transaction((-> result), keyword()) :: {:ok, result} | {:error, term()}
        when result: term()
  def durable_transaction(fun, opts \\ []) when is_function(fun, 0) do
    Gamend.AfterCommit.transaction(
      fn ->
        if postgres?() do
          query!("SET LOCAL synchronous_commit = on", [])
        end

        fun.()
      end,
      opts
    )
  end

  # Built at runtime rather than compared against the compile-time constant:
  # when SQLite is the compiled adapter, Elixir's type checker folds a literal
  # comparison to `false` and warns on the branch below it.
  defp postgres? do
    __adapter__() == Module.concat([Ecto, Adapters, Postgres])
  end

  @doc """
  Runs `fun`, answering `{:error, reason}` when it violates a foreign key --
  however the adapter reports it.

  The contexts check the referenced row exists first
  (`Gamend.Accounts.user_exists?/1`), but the row can still be deleted between
  that check and the write. This closes that window: the race answers like the
  check would have, instead of a 500 or a changeset.

  The adapters report the violation differently, which is why both forms are
  handled here:

    * SQLite, the default, does not say *which* constraint an INSERT violated,
      so `Ecto.Changeset.foreign_key_constraint/2` cannot match and Ecto raises
      `Ecto.ConstraintError`.
    * Postgres names the constraint, so the changeset declaration matches and
      `fun` returns `{:error, changeset}` -- or `{:error, {tag, changeset}}`
      from a context that tags its failures -- with a `constraint: :foreign`
      error on the key.

  Handling only the first answered `:user_not_found` on SQLite and a
  validation changeset on Postgres for the same race. Any other constraint
  error is re-raised, and any other error result is returned as it was.
  """
  @spec rescue_foreign_key(term(), (-> result)) :: result | {:error, term()} when result: term()
  def rescue_foreign_key(reason, fun) when is_function(fun, 0) do
    case fun.() do
      {:error, error} = result ->
        if foreign_key_error?(error), do: {:error, reason}, else: result

      result ->
        result
    end
  rescue
    error in Ecto.ConstraintError ->
      if error.type == :foreign_key,
        do: {:error, reason},
        else: reraise(error, __STACKTRACE__)
  end

  defp foreign_key_error?(%Ecto.Changeset{errors: errors}) do
    Enum.any?(errors, fn {_field, {_message, opts}} -> opts[:constraint] == :foreign end)
  end

  defp foreign_key_error?({_tag, %Ecto.Changeset{} = changeset}),
    do: foreign_key_error?(changeset)

  defp foreign_key_error?(_error), do: false

  @doc """
  Runs `fun`, answering `{:error, reason}` when the row it updates or deletes
  was deleted first.

  A struct read before a concurrent delete still names its row, and
  `Repo.update/2` or `Repo.delete/2` on it raises `Ecto.StaleEntryError`. This
  is the companion to `rescue_foreign_key/2` for that window: the race answers
  as a read after the delete would have, instead of a 500. Both adapters raise
  the same error, so there is one form to handle.
  """
  @spec rescue_stale(term(), (-> result)) :: result | {:error, term()} when result: term()
  def rescue_stale(reason, fun) when is_function(fun, 0) do
    fun.()
  rescue
    Ecto.StaleEntryError -> {:error, reason}
  end

  @doc """
  Locks the rows `query` reads until the transaction ends: `:update` against
  every other locker and writer, `:share` against writers only, so holders of
  `:share` run side by side.

  `:no_key_update` is the lock an `UPDATE` of non-key columns takes: it
  excludes other writers and lockers, but not the `FOR KEY SHARE` a foreign
  key check takes on the row it points at. Use it to read a row you are
  about to update in a transaction that may also insert a row referencing
  it. `:update` there deadlocks: two such transactions each hold the other's
  key share and wait for it.

  Postgres only. SQLite has no row locks (`FOR UPDATE` raises there), and its
  single writer under `default_transaction_mode: :immediate` already runs every
  write transaction alone, so there the query comes back unchanged.
  """
  @spec lock_rows(Ecto.Queryable.t(), :update | :no_key_update | :share) ::
          Ecto.Queryable.t()
  def lock_rows(query, :update) do
    if postgres?(), do: Ecto.Query.lock(query, "FOR UPDATE"), else: query
  end

  def lock_rows(query, :no_key_update) do
    if postgres?(), do: Ecto.Query.lock(query, "FOR NO KEY UPDATE"), else: query
  end

  def lock_rows(query, :share) do
    if postgres?(), do: Ecto.Query.lock(query, "FOR SHARE"), else: query
  end

  @doc """
  The rows of `query` as one to update or delete many of them with, its row
  locks taken in id order.

  A bare `update_all/2` or `delete_all/2` locks its rows in whatever order the
  database finds them. Two that overlap (one by an id list, one by a foreign
  key) can each hold a row the other waits for, and Postgres kills one. Taken
  in one order they queue instead. Use it on any statement that writes several
  rows another statement may also write several of:

      from(u in User, where: u.lobby_id == ^lobby_id)
      |> Repo.in_lock_order()
      |> Repo.update_all(set: [lobby_id: nil])

  `strength` is `:no_key_update` for an update of plain columns (the default)
  and `:update` for a delete or an update of a unique or referenced column.
  The conditions are checked again on the row as locked. Pass a query on one
  table with no `select` of its own; add that to the result.

  A single writer has no order to keep, so on SQLite the query comes back
  unchanged.
  """
  @spec in_lock_order(Ecto.Queryable.t(), :no_key_update | :update) :: Ecto.Queryable.t()
  def in_lock_order(queryable, strength \\ :no_key_update) do
    if postgres?() do
      %Ecto.Query{from: %{source: {_table, schema}}} = query = Ecto.Queryable.to_query(queryable)

      locked =
        query
        |> Ecto.Query.exclude(:order_by)
        |> Ecto.Query.order_by([row], asc: row.id)
        |> Ecto.Query.select([row], row.id)
        |> lock_rows(strength)

      Ecto.Query.from(row in schema, where: row.id in subquery(locked))
    else
      queryable
    end
  end

  # How long the giving-way side waits for one lock, and in all. The first is
  # well under Postgres's `deadlock_timeout` (1 s), so it lets go before the
  # database looks for a victim.
  @give_way_lock_timeout "200ms"
  @give_way_for_ms 15_000

  @doc """
  Runs `fun` in a transaction (`Gamend.AfterCommit.transaction/2`) that gives
  way: when a row it needs stays locked, it lets go of everything it holds,
  waits a moment and runs `fun` again.

  For a delete that cascades. Deleting a user locks the user and then every row
  that points at it, in an order nothing controls, while a transaction writing
  one of those rows may need the user (any second write of a row checks its
  foreign keys again). No lock order covers every table that references
  another, a plugin's included, so the delete is the side that steps back, and
  the other one is never the deadlock's victim.

      Repo.give_way(fn -> Repo.delete_all(old_users) end)

  `delete_giving_way/1` is this for one row, `delete_all_giving_way/1` for a
  query's, and `Gamend.Lock.serialize/4` takes `give_way: true` for a delete
  under a lock. `fun` may run several times, so it only does database work and
  `Gamend.AfterCommit.defer/1`. The answer is the transaction's. After
  #{div(@give_way_for_ms, 1000)} seconds of finding the rows locked, the
  database's error is raised.

  Inside a transaction already open, letting go would not release what that
  transaction holds, so `fun` just runs. On SQLite there is one writer and
  nothing to give way to.
  """
  @spec give_way((-> result)) :: {:ok, result} | {:error, term()} when result: term()
  def give_way(fun) when is_function(fun, 0) do
    if postgres?() and not in_transaction?() do
      give_way(fun, System.monotonic_time(:millisecond) + @give_way_for_ms)
    else
      Gamend.AfterCommit.transaction(fun)
    end
  end

  defp give_way(fun, deadline) do
    attempt = fn ->
      query!("SET LOCAL lock_timeout = '#{@give_way_lock_timeout}'", [])
      fun.()
    end

    try do
      Gamend.AfterCommit.attempt(fn -> Gamend.AfterCommit.transaction(attempt) end)
    rescue
      error ->
        if lock_conflict?(error) and System.monotonic_time(:millisecond) < deadline,
          do: :locked,
          else: reraise(error, __STACKTRACE__)
    end
    |> case do
      :locked ->
        Process.sleep(Enum.random(10..50))
        give_way(fun, deadline)

      result ->
        result
    end
  end

  @doc """
  `Repo.delete/1` for a row others reference: the delete gives way to whoever
  is writing the rows it cascades to (`give_way/1`). Inside an open
  transaction it is a plain delete, and the one that opened it gives way.
  """
  @spec delete_giving_way(struct) :: {:ok, struct} | {:error, Ecto.Changeset.t()}
        when struct: Ecto.Schema.t()
  def delete_giving_way(struct) do
    if postgres?() and not in_transaction?() do
      give_way(fn ->
        case delete(struct) do
          {:ok, deleted} -> deleted
          {:error, changeset} -> rollback(changeset)
        end
      end)
    else
      delete(struct)
    end
  end

  @doc """
  `Repo.delete_all/1` for a prune: it takes many rows in no order, so it steps
  back from one being written (`give_way/1`) and its writer never fails for a
  sweep.
  """
  @spec delete_all_giving_way(Ecto.Queryable.t()) :: {non_neg_integer(), nil | [term()]}
  def delete_all_giving_way(queryable) do
    {:ok, result} = give_way(fn -> delete_all(queryable) end)
    result
  end

  @doc """
  Whether `error` is Postgres giving up on a lock: a deadlock it broke
  (`40P01`) or a `lock_timeout` that ran out (`55P03`). The transaction it was
  raised in is over.
  """
  @spec lock_conflict?(term()) :: boolean()
  def lock_conflict?(%{postgres: %{code: code}}),
    do: code in [:deadlock_detected, :lock_not_available]

  def lock_conflict?(_error), do: false

  @doc """
  Updates the one row `query` matches, only while it still matches, and
  answers that row as the database now holds it.

  The way to keep a rule that a read made earlier cannot: put the
  precondition in `query`, and the statement either finds the row still in
  that state and changes it, or finds nothing and answers
  `{:error, :precondition_failed}`. Check and write are one statement, so two
  callers racing cannot both pass, on either adapter or across nodes, and no
  lock is taken beyond the row the `UPDATE` writes.

  The row comes back through `RETURNING`, so it is never a copy read before
  the write. On Postgres a writer that waited for another's commit re-checks
  the condition against the committed row and answers that newer version: a
  side the other transaction filled in is there.

      from(p in QuestProgress,
        where: p.id == ^id and p.status == "completed" and p.claim_count == ^seen
      )
      |> Repo.compare_and_set(set: [status: "claimed"], inc: [lock_version: 1])

  `query` must pin one row: its primary key or a unique index, plus the
  precondition. Matching several is a bug, and raises.
  """
  @spec compare_and_set(Ecto.Queryable.t(), keyword()) ::
          {:ok, Ecto.Schema.t()} | {:error, :precondition_failed}
  def compare_and_set(query, updates) when is_list(updates) do
    query
    |> Ecto.Query.exclude(:select)
    |> Ecto.Query.select([row], row)
    |> update_all(updates)
    |> case do
      {1, [row]} ->
        {:ok, row}

      {0, _} ->
        {:error, :precondition_failed}

      {count, _} ->
        raise ArgumentError,
              "compare_and_set/2 updated #{count} rows; its query must pin one row"
    end
  end

  @doc ~S"""
  Escapes `LIKE` wildcards (`%`, `_`) and the escape character (`\`) in
  user-supplied search input so it matches literally.

  Queries must pair the escaped pattern with an explicit escape clause,
  because SQLite (unlike Postgres) has no default `LIKE` escape character:

      fragment("? LIKE ? ESCAPE '\\'", u.name, ^("%" <> Repo.escape_like(term) <> "%"))
  """
  @spec escape_like(String.t()) :: String.t()
  def escape_like(str) when is_binary(str) do
    str
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  @doc ~S"""
  Builds a case-insensitive "contains" `LIKE` pattern from user search input,
  or `nil` when the input is blank and the caller should not filter at all.

  Pair it with a lowercased column so both adapters agree on case:

      fragment("lower(coalesce(?, '')) LIKE ? ESCAPE '\\'", u.username, ^pattern)
  """
  @spec search_pattern(term()) :: String.t() | nil
  def search_pattern(term) when is_binary(term) do
    case term |> String.trim() |> String.downcase() do
      "" -> nil
      normalized -> "%" <> escape_like(normalized) <> "%"
    end
  end

  def search_pattern(_term), do: nil

  @doc """
  Like `get/3`, but returns `nil` (instead of raising `Ecto.Query.CastError`)
  when `id` is not a valid UUID. Use for lookups whose id comes from external
  input (URL params, channel payloads, hook args).
  """
  @spec get_uuid(Ecto.Queryable.t(), term(), Keyword.t()) :: Ecto.Schema.t() | nil
  def get_uuid(queryable, id, opts \\ []) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> get(queryable, uuid, opts)
      :error -> nil
    end
  end

  @doc """
  Like `get!/3`, but raises `Ecto.NoResultsError` (instead of
  `Ecto.Query.CastError`) when `id` is not a valid UUID, so invalid ids from
  external input surface as 404s rather than 400s.
  """
  @spec get_uuid!(Ecto.Queryable.t(), term(), Keyword.t()) :: Ecto.Schema.t()
  def get_uuid!(queryable, id, opts \\ []) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> get!(queryable, uuid, opts)
      :error -> raise Ecto.NoResultsError, queryable: queryable
    end
  end
end
