defmodule Gamend.Modules.ExampleTurnBased.Duel do
  @moduledoc """
  The rules of a duel, as plain functions on a struct: no process, no clock and
  no database, so every case can be tested without any of them.

  `dump/1` leaves out the choices of the round being played. They live in
  memory alone: a match put back from its checkpoint plays that round again.
  """

  @beats %{"rock" => "scissors", "paper" => "rock", "scissors" => "paper"}
  @choices Map.keys(@beats)
  @to_win 2
  # Equal choices win nobody the round, so a duel needs an end of its own.
  @max_rounds 7
  # Rounds in a row with no choice from anyone: both players are gone.
  @max_idle 2

  # How a match ends.
  @score "score"
  @forfeit "forfeit"
  @void "void"

  defstruct players: [],
            round: 1,
            score: %{},
            choices: %{},
            last_round: %{},
            idle: 0,
            outcome: nil,
            revision: 0

  @type t :: %__MODULE__{}

  @spec new([String.t()]) :: t()
  def new([_, _] = players) do
    %__MODULE__{players: players, score: Map.new(players, &{&1, 0})}
  end

  @doc """
  `user_id` chooses. The second choice ends the round. The same choice again is
  no error, so a client that got no answer can send it again.
  """
  @spec move(t(), String.t(), integer(), String.t()) :: {:ok, t()} | {:error, atom()}
  def move(duel, user_id, round, choice) do
    cond do
      user_id not in duel.players -> {:error, :not_in_match}
      duel.outcome != nil -> {:error, :match_over}
      round != duel.round -> {:error, :stale_round}
      choice not in @choices -> {:error, :invalid_choice}
      Map.get(duel.choices, user_id, choice) != choice -> {:error, :already_chosen}
      true -> {:ok, choose(duel, user_id, choice)}
    end
  end

  defp choose(duel, user_id, choice) do
    duel = %{duel | choices: Map.put(duel.choices, user_id, choice)}
    if map_size(duel.choices) == 2, do: end_round(duel), else: duel
  end

  @doc "The round's time is up: who chose wins it, over who did not."
  @spec time_up(t()) :: t()
  def time_up(duel), do: end_round(duel)

  @doc "`user_id` left: the other player wins."
  @spec forfeit(t(), String.t()) :: t()
  def forfeit(%{outcome: nil} = duel, user_id) do
    case duel.players -- [user_id] do
      [winner] -> finish(duel, @forfeit, winner)
      _not_a_player -> duel
    end
  end

  def forfeit(duel, _user_id), do: duel

  @doc "What a match that never got to its end is recorded as."
  @spec void() :: map()
  def void, do: %{"reason" => @void, "winner" => ""}

  defp end_round(duel) do
    winner = round_winner(duel.players, duel.choices)

    %{
      duel
      | score: if(winner == "", do: duel.score, else: Map.update!(duel.score, winner, &(&1 + 1))),
        last_round: %{"round" => duel.round, "choices" => duel.choices, "winner" => winner},
        idle: if(duel.choices == %{}, do: duel.idle + 1, else: 0),
        choices: %{},
        round: duel.round + 1
    }
    |> end_match()
  end

  defp round_winner([a, b], choices) do
    case {choices[a], choices[b]} do
      {same, same} -> ""
      {_chose, nil} -> a
      {nil, _chose} -> b
      {choice, other} -> if @beats[choice] == other, do: a, else: b
    end
  end

  defp end_match(duel) do
    [{leader, best}, {_, second}] = Enum.sort_by(duel.score, &elem(&1, 1), :desc)

    cond do
      duel.idle >= @max_idle -> %{duel | outcome: void()}
      best >= @to_win -> finish(duel, @score, leader)
      duel.round <= @max_rounds -> duel
      best == second -> finish(duel, @score, "")
      true -> finish(duel, @score, leader)
    end
  end

  defp finish(duel, reason, winner),
    do: %{duel | choices: %{}, outcome: %{"reason" => reason, "winner" => winner}}

  @doc """
  The match as `user_id` may see it. The opponent's choice is not in it, only
  that there is one: what a client is never sent, it cannot show.
  """
  @spec view(t(), String.t()) :: map()
  def view(duel, user_id) do
    %{
      "round" => duel.round,
      "score" => duel.score,
      "your_choice" => Map.get(duel.choices, user_id, ""),
      "opponent_chose" => duel.choices |> Map.delete(user_id) |> map_size() > 0,
      "last_round" => duel.last_round,
      "outcome" => duel.outcome || %{}
    }
  end

  @spec dump(t()) :: map()
  def dump(duel) do
    %{
      "players" => duel.players,
      "round" => duel.round,
      "score" => duel.score,
      "last_round" => duel.last_round,
      "idle" => duel.idle,
      "outcome" => duel.outcome,
      "revision" => duel.revision
    }
  end

  @spec load(map()) :: t()
  def load(stored) do
    %__MODULE__{
      players: stored["players"],
      round: stored["round"],
      score: stored["score"],
      last_round: stored["last_round"],
      idle: stored["idle"],
      outcome: stored["outcome"],
      revision: stored["revision"]
    }
  end
end
