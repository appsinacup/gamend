defmodule Gamend.Modules.ExampleTurnBased do
  @moduledoc """
  A turn-based match, end to end: rock, paper, scissors, first to two rounds.

  Two players queue with `{"match_params": {"mode": "duel"}}`. Both choose in
  secret, a round ends when both have chosen or its time is up, and the match
  leaves one result per player.

  | Module | Is |
  |---|---|
  | this one | the hooks core calls and the two functions a client calls |
  | `ExampleTurnBased.Duel` | the rules, pure: no process, clock or database |
  | `ExampleTurnBased.Match` | one process per match: the live state, moves in turn, the clock |
  | `ExampleTurnBased.Store` | what is written: a checkpoint per round, the results |

  For a game of your own, replace `Duel` and keep the rest. The guide is
  `/docs/turn-based-matches`.
  """

  # Every public function here that is not a hook can be called by a client, so
  # the rest of the plugin lives in modules of its own.
  use Gamend.Hooks

  alias Gamend.Hooks
  alias Gamend.Modules.ExampleTurnBased.Match
  alias Gamend.Modules.ExampleTurnBased.Store

  @match_params "match_params"
  @mode "mode"
  @duel "duel"
  @checkpoint Store.key()

  # ── Called by a client ────────────────────────────────────────────────────

  @doc """
  The match as the caller may see it: what a client asks for as it opens the
  match and after every reconnect.
  """
  def duel_state do
    with_match(&Match.state/2)
  end

  @doc """
  The caller's choice for `round`: "rock", "paper" or "scissors". The round is
  named so a move that arrives late is refused, not played in the next one.
  """
  def duel_move(round, choice) when is_integer(round) and is_binary(choice) do
    with_match(&Match.move(&1, &2, round, choice))
  end

  # The player is who called, never an argument.
  defp with_match(fun) do
    case Hooks.caller_user() do
      %{id: user_id, lobby_id: lobby_id} when is_binary(lobby_id) -> fun.(lobby_id, user_id)
      _not_seated -> {:error, :no_match}
    end
  end

  # ── Called by core ────────────────────────────────────────────────────────

  @doc "A duel is two players, whatever the client asked for."
  @impl true
  def before_matchmaking_join(_user, %{@match_params => %{@mode => @duel}} = attrs) do
    {:ok, Map.merge(attrs, %{"min_players" => 2, "max_players" => 2})}
  end

  def before_matchmaking_join(_user, attrs), do: {:ok, attrs}

  @impl true
  def after_matchmaking_matched([%{match_params: %{@mode => @duel}} | _] = tickets, lobby_id) do
    Match.start(lobby_id, Enum.map(tickets, & &1.user_id))
  end

  def after_matchmaking_matched(_tickets, _lobby_id), do: :ok

  @doc "Leaving is losing. Only a lost connection is not: the clock decides that."
  @impl true
  def after_lobby_leave(user, lobby), do: Match.leave(lobby.id, user.id)

  @doc "A match whose lobby is gone (an admin, the abandoned sweep) counts for nobody."
  @impl true
  def after_lobby_deleted(lobby), do: Match.abandon(lobby.id)

  @doc "The checkpoint is the server's; a player's view of it is `duel_state/0`."
  @impl true
  def before_kv_get(@checkpoint, _opts), do: :server_only
  def before_kv_get(key, opts), do: super(key, opts)

  @doc "The one event this plugin pushes, on each player's own user channel."
  def realtime_events do
    %{Match.event() => "The duel moved: the match as this player may see it"}
  end
end
