defmodule Gamend.Modules.ExampleTurnBased.Store do
  @moduledoc """
  What a duel writes: a checkpoint as it opens and as each round ends, and one
  result per player. A choice writes nothing.

  Every write runs under one lock per lobby and in one transaction, so the
  checkpoint and the results never disagree. Every write moves the checkpoint's
  revision, `claim/1` included, and `save/2` writes only over the revision it was
  built from: with two processes for one match (nodes that lost sight of each
  other) the one that started last goes on, and the match ends once.
  """

  alias Gamend.KV
  alias Gamend.Lock
  alias Gamend.Modules.ExampleTurnBased.Duel
  alias Gamend.Results

  @key "example_duel"
  @kind "example_duel"
  @open "open"

  @doc "The key the checkpoint is under, scoped to the lobby."
  def key, do: @key

  @doc "A duel opened for `lobby_id`; one that is already there is left alone."
  @spec open(String.t(), [String.t()]) :: :ok | {:error, term()}
  def open(lobby_id, players) do
    locked(lobby_id, fn ->
      with :none <- read(lobby_id),
           {:ok, _entry} <- put(lobby_id, Duel.new(players)) do
        Enum.each(players, fn user_id ->
          {:ok, _result} = Results.start(user_id, @kind, lobby_id: lobby_id)
        end)
      else
        {:ok, _already_open} -> :ok
        {:error, _lobby_gone} = error -> error
      end
    end)
  end

  @doc "Whether `lobby_id` has a duel. Cached: asked for every lobby anyone leaves."
  @spec exists?(String.t()) :: boolean()
  def exists?(lobby_id), do: match?({:ok, _entry}, KV.get(@key, lobby_id: lobby_id))

  @doc """
  The duel as last written, for a process that starts: its own from now on, at
  a new revision, so one still running for it elsewhere can write no more.
  """
  @spec claim(String.t()) :: {:ok, Duel.t()} | :none
  def claim(lobby_id) do
    locked(lobby_id, fn ->
      with {:ok, %Duel{outcome: nil} = duel} <- read(lobby_id) do
        duel = %{duel | revision: duel.revision + 1}
        {:ok, _entry} = put(lobby_id, duel)
        {:ok, duel}
      end
    end)
  end

  @doc """
  `duel` written, with the round that just ended and, at the end, the results
  closed. `{:error, :superseded}` when the lobby is gone or another process
  wrote since this one read.
  """
  @spec save(String.t(), Duel.t()) :: {:ok, Duel.t()} | {:error, :superseded}
  def save(lobby_id, %Duel{revision: revision} = duel) do
    locked(lobby_id, fn ->
      case read(lobby_id) do
        {:ok, %Duel{revision: ^revision} = before} ->
          duel = %{duel | revision: revision + 1}
          {:ok, _entry} = put(lobby_id, duel)
          if duel.round > before.round, do: record_round(lobby_id, duel.last_round)
          if duel.outcome, do: close_results(lobby_id, duel.outcome)
          {:ok, duel}

        _gone_or_newer ->
          {:error, :superseded}
      end
    end)
  end

  @doc "The results a deleted lobby left open, closed as void."
  @spec void(String.t()) :: :ok
  def void(lobby_id) do
    # Asked of every deleted lobby, so the lock is only for one that has any.
    if open_results(lobby_id) != [] do
      locked(lobby_id, fn -> close_results(lobby_id, Duel.void()) end)
    end

    :ok
  end

  # A player whose account is deleted takes their result with them. One gone
  # between the list of open results and its write rolls the whole write back,
  # and the next try no longer lists it.
  defp locked(lobby_id, fun, tries \\ 3) do
    case Lock.serialize(@key, lobby_id, fun) do
      {:ok, answer} -> answer
      {:error, _rolled_back} when tries > 1 -> locked(lobby_id, fun, tries - 1)
      {:error, reason} -> raise "duel of lobby #{lobby_id} not written: #{inspect(reason)}"
    end
  end

  defp read(lobby_id) do
    case KV.get(@key, lobby_id: lobby_id) do
      {:ok, %{value: value}} -> {:ok, Duel.load(value)}
      :error -> :none
    end
  end

  # No `before_kv_put` hook: none may run inside a lock.
  defp put(lobby_id, duel),
    do: KV.put(@key, Duel.dump(duel), %{}, lobby_id: lobby_id, skip_hooks: true)

  defp open_results(lobby_id),
    do: Results.list(%{lobby_id: lobby_id, kind: @kind, status: @open})

  defp record_round(lobby_id, last_round) do
    for result <- open_results(lobby_id) do
      won = if last_round["winner"] == result.user_id, do: 1, else: 0
      Results.record(result, "round", won, last_round)
    end
  end

  # Only the results still open, so a match is closed once.
  defp close_results(lobby_id, outcome) do
    for result <- open_results(lobby_id) do
      won = if outcome["winner"] == result.user_id, do: 1, else: 0

      with {:ok, _event} <- Results.record(result, "outcome", won, outcome),
           do: Results.finish(result)
    end

    # A reward goes here, with an idempotency key made of the lobby's id:
    # Economy.grant(winner, "gold", 10, idempotency_key: "duel:" <> lobby_id)
    :ok
  end
end
