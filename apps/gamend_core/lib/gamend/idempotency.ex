defmodule Gamend.Idempotency do
  @moduledoc """
  A call a client may send again without it running twice.

  A client that lost the reply to a call cannot tell whether the call took
  effect. It sends the call again with the same *idempotency key*, a string of
  its own making, and gets the first call's reply back: the action runs once.

  A key belongs to its caller and to what was called (the `scope`), so two
  players, or two endpoints, never meet on one key. What a key answers:

  | The key is | Answer |
  |---|---|
  | new | the action runs, and its reply is kept |
  | finished | the kept reply; nothing runs |
  | still running | `{:error, :idempotency_in_progress}` |
  | sent before with another request | `{:error, :idempotency_key_reused}` |
  | ended with no reply kept | `{:error, :idempotency_outcome_unknown}` |
  | not 1 to 255 printable characters | `{:error, :idempotency_key_invalid}` |

  A key never runs its action a second time. A call that ended in a server
  error or a timeout, whose server stopped while it ran, or whose reply was
  larger than `max_idempotent_reply_size`, has no reply to give back, and
  running it again could apply it twice: its key answers
  `idempotency_outcome_unknown` from then on, and the client reads the state
  it meant to change. A key is forgotten after
  `GAMEND_RETENTION_IDEMPOTENCY_KEYS_HOURS` (`Gamend.Retention`).

  ## Where it runs

  Core calls this for every transport: the `Idempotency-Key` header of a
  signed-in API request (`GamendWeb.Plugs.Idempotency`), and the
  `idempotency_key` of a `call_hook` over HTTP, the socket or WebRTC
  (`Gamend.Hooks.HookSchemas`). A host calls `run/5` for a path of its own
  that neither covers, such as a LiveView event:

      Gamend.Idempotency.run(user.id, "shop:buy", key, params, fn _claim ->
        Shop.buy(user, params)
      end)

  Call it outside a transaction: the claim has to be committed before the
  action runs, for a second request to see it.

  ## The rule is the write

  The claim is an insert under a unique index on the caller and the key, so
  of two requests that arrive together one inserts and runs, and the other
  reads the row and answers `idempotency_in_progress`.
  """

  import Ecto.Query

  require Gamend.Idempotency.Status, as: Status
  require Logger

  alias Ecto.Changeset
  alias Gamend.Idempotency.Record
  alias Gamend.Repo

  # How long a `started` row reads as still running. Past it the server that
  # claimed it has stopped, or lost its reply on the way to the row.
  @lease_seconds 300

  @max_key_bytes 255
  @max_scope 255

  @typedoc """
  A claimed key, for `finish/2`, `release/1` and `lose/1`. `token` is unique
  to the caller, the scope and the key together: a string safe to build
  another key from, such as a ledger's (`Gamend.Hooks.idempotency_key/0`).
  """
  @type claim :: %{id: String.t(), token: String.t()}

  @typedoc "Why a key did not run its action."
  @type refusal ::
          :idempotency_key_invalid
          | :idempotency_key_reused
          | :idempotency_in_progress
          | :idempotency_outcome_unknown
          | :user_not_found

  @typedoc "What becomes of a claimed key once its action answered."
  @type outcome :: :keep | :release | :lose

  @doc """
  Runs `fun` once for `key`, and answers what it answered, now or on any
  later call with the same key and `request`.

  `request` is any term that says what was asked (the arguments, the body): a
  key sent again with another one is refused. `fun` takes the claim. `settle`
  reads `fun`'s answer and says what becomes of the key: `:keep` the answer
  for a retry (the default, whatever the answer), `:release` the key because
  nothing ran, so a retry runs again, or `:lose` it because what ran is
  unknown.

  If `fun` raises, the key is lost and the exception goes on.
  """
  @spec run(String.t(), String.t(), term(), term(), (claim() -> result)) ::
          result | {:error, refusal()}
        when result: term()
  @spec run(String.t(), String.t(), term(), term(), (claim() -> result), (result -> outcome())) ::
          result | {:error, refusal()}
        when result: term()
  def run(user_id, scope, key, request, fun, settle \\ fn _result -> :keep end)
      when is_function(fun, 1) and is_function(settle, 1) do
    case claim(user_id, scope, key, request) do
      {:ok, claim} ->
        result = run_claimed(claim, fun)

        case settle.(result) do
          :keep -> finish(claim, result)
          :release -> release(claim)
          :lose -> lose(claim)
        end

        result

      {:replay, reply} ->
        reply

      {:error, _reason} = refused ->
        refused
    end
  end

  defp run_claimed(claim, fun) do
    fun.(claim)
  catch
    kind, reason ->
      lose(claim)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  @doc """
  Claims `key` for one run of what `scope` names.

  `{:ok, claim}` means the caller runs the action and then says how it ended:
  `finish/2`, `release/1` or `lose/1`. `{:replay, reply}` is the reply an
  earlier call finished with. `run/6` does all of it around a function; a
  caller that cannot wrap its action, as a plug cannot wrap a controller,
  calls these.
  """
  @spec claim(String.t(), String.t(), term(), term()) ::
          {:ok, claim()} | {:replay, term()} | {:error, refusal()}
  def claim(user_id, scope, key, request) when is_binary(user_id) and is_binary(scope) do
    if valid_key?(key) do
      key_hash = key_hash(user_id, scope, key)
      insert_or_read(user_id, key_hash, scope, fingerprint(request), 2)
    else
      {:error, :idempotency_key_invalid}
    end
  end

  @doc "Whether `key` can be an idempotency key: 1 to 255 bytes of printable text."
  @spec valid_key?(term()) :: boolean()
  def valid_key?(key) when is_binary(key) do
    byte_size(key) in 1..@max_key_bytes and String.printable?(key)
  end

  def valid_key?(_key), do: false

  @doc """
  Keeps `reply` as the claimed key's answer. A reply larger than
  `max_idempotent_reply_size` is not kept: the key is lost, and says so in
  the log.
  """
  @spec finish(claim(), term()) :: :ok
  def finish(%{id: id} = claim, reply) do
    stored = :erlang.term_to_binary(reply, [:compressed])
    limit = Gamend.Limits.get(:max_idempotent_reply_size)

    if byte_size(stored) > limit do
      Logger.warning(
        "idempotency: a reply of #{byte_size(stored)} bytes is over " <>
          "max_idempotent_reply_size (#{limit}) and was not kept; its key answers " <>
          "idempotency_outcome_unknown"
      )

      lose(claim)
    else
      settle(id, status: Status.finished(), reply: stored)
    end
  end

  @doc "Forgets the claimed key: nothing ran, so the same key may run again."
  @spec release(claim()) :: :ok
  def release(%{id: id}) do
    _ = Repo.delete_all(from(r in Record, where: r.id == ^id))
    :ok
  end

  @doc "Marks the claimed key as ended with no reply to give back."
  @spec lose(claim()) :: :ok
  def lose(%{id: id}), do: settle(id, status: Status.lost())

  @doc "Keys claimed more than `hours` ago. For `Gamend.Retention`."
  @spec older_than_query(pos_integer()) :: Ecto.Query.t()
  def older_than_query(hours) when is_integer(hours) and hours > 0 do
    cutoff = DateTime.add(DateTime.utc_now(:second), -hours, :hour)
    from(r in Record, where: r.inserted_at < ^cutoff)
  end

  # Only a row still `started` moves: a key settles once.
  defp settle(id, changes) do
    changes = Keyword.put(changes, :updated_at, DateTime.utc_now(:second))

    _ =
      Repo.update_all(
        from(r in Record, where: r.id == ^id and r.status == ^Status.started()),
        set: changes
      )

    :ok
  end

  # The insert is the claim. Losing it to the unique index means another
  # request holds the key, and its row says what to answer. The row can be
  # pruned between the two statements, so the insert is tried once more.
  defp insert_or_read(_user_id, _key_hash, _scope, _fingerprint, 0),
    do: {:error, :idempotency_in_progress}

  defp insert_or_read(user_id, key_hash, scope, fingerprint, tries) do
    case insert(user_id, key_hash, scope, fingerprint) do
      {:ok, %Record{id: id}} ->
        {:ok, %{id: id, token: Base.encode16(key_hash, case: :lower)}}

      {:error, :user_not_found} = gone ->
        gone

      {:error, %Changeset{}} ->
        case Repo.get_by(Record, user_id: user_id, key_hash: key_hash) do
          %Record{} = record -> answer(record, fingerprint)
          nil -> insert_or_read(user_id, key_hash, scope, fingerprint, tries - 1)
        end
    end
  end

  defp insert(user_id, key_hash, scope, fingerprint) do
    changeset =
      %Record{}
      |> Changeset.change(%{
        user_id: user_id,
        key_hash: key_hash,
        scope: String.slice(scope, 0, @max_scope),
        fingerprint: fingerprint,
        status: Status.started()
      })
      |> Changeset.unique_constraint([:user_id, :key_hash])
      |> Changeset.foreign_key_constraint(:user_id)

    # The caller's account can be deleted between its sign-in check and here.
    Repo.rescue_foreign_key(:user_not_found, fn -> Repo.insert(changeset) end)
  end

  defp answer(%Record{fingerprint: stored}, fingerprint) when stored != fingerprint,
    do: {:error, :idempotency_key_reused}

  defp answer(%Record{status: Status.finished(), reply: reply}, _fingerprint) do
    {:replay, :erlang.binary_to_term(reply, [:safe])}
  rescue
    # A term the node cannot read back: an atom of a plugin that is no longer
    # loaded. There is no reply to give.
    ArgumentError ->
      Logger.warning("idempotency: a kept reply could not be read back")
      {:error, :idempotency_outcome_unknown}
  end

  defp answer(%Record{status: Status.started(), inserted_at: at}, _fingerprint) do
    if DateTime.diff(DateTime.utc_now(), at) < @lease_seconds,
      do: {:error, :idempotency_in_progress},
      else: {:error, :idempotency_outcome_unknown}
  end

  defp answer(%Record{}, _fingerprint), do: {:error, :idempotency_outcome_unknown}

  defp key_hash(user_id, scope, key),
    do: :crypto.hash(:sha256, [user_id, 0, scope, 0, key])

  # `:deterministic`, so two equal maps hash alike however they were built.
  defp fingerprint(request),
    do: :crypto.hash(:sha256, :erlang.term_to_binary(request, [:deterministic]))
end
