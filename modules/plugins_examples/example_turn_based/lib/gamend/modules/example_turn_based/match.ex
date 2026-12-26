defmodule Gamend.Modules.ExampleTurnBased.Match do
  @moduledoc """
  One process per match: it holds the live state, so moves, the clock and a
  player leaving are taken one at a time, in the order they arrive.

  The name is `:global`, one per lobby across connected nodes, so a player
  whose socket is on another node reaches the same process. It starts when it
  is first needed and reads the last checkpoint: after a crash or a deploy the
  next call from either player puts the match back, at the start of the round
  it was in.

  Both players are pushed the whole view on every change (`event/0`), never a
  difference, so one that is missed costs nothing.
  """

  use GenServer

  alias Gamend.Lobbies
  alias Gamend.Modules.ExampleTurnBased.Duel
  alias Gamend.Modules.ExampleTurnBased.Store
  alias Gamend.Realtime

  @event "example_duel_state"

  @doc "The realtime event both players get, on their own user channel."
  def event, do: @event

  @doc "The supervisor the matches run under."
  def supervisor, do: __MODULE__.Supervisor

  # ── Calls ─────────────────────────────────────────────────────────────────

  @doc "A match for the two `players` seated in `lobby_id`."
  def start(lobby_id, [_, _] = players) do
    with :ok <- Store.open(lobby_id, players),
         {:ok, _pid} <- ensure_started(lobby_id),
         do: :ok
  end

  def start(_lobby_id, _players), do: {:error, :not_two_players}

  def state(lobby_id, user_id), do: call(lobby_id, {:state, user_id})

  def move(lobby_id, user_id, round, choice), do: call(lobby_id, {:move, user_id, round, choice})

  def leave(lobby_id, user_id), do: call(lobby_id, {:leave, user_id})

  @doc "The lobby is gone: its results are closed and its process stops."
  def abandon(lobby_id) do
    Store.void(lobby_id)

    case :global.whereis_name(name(lobby_id)) do
      :undefined -> :ok
      pid -> GenServer.cast(pid, :abandon)
    end
  end

  defp call(lobby_id, message) do
    with {:ok, pid} <- ensure_started(lobby_id), do: GenServer.call(pid, message)
  catch
    # It ended between finding it and asking it.
    :exit, {reason, _call} when reason in [:normal, :noproc] -> {:error, :no_match}
    # Its node went, or two nodes that met again kept the other one.
    :exit, {{:nodedown, _node}, _call} -> {:error, :try_again}
    :exit, {:killed, _call} -> {:error, :try_again}
  end

  # Registering the name decides who wins when two callers start it at once.
  defp ensure_started(lobby_id) do
    case :global.whereis_name(name(lobby_id)) do
      :undefined -> if Store.exists?(lobby_id), do: start_child(lobby_id), else: no_match()
      pid -> {:ok, pid}
    end
  end

  defp no_match, do: {:error, :no_match}

  defp start_child(lobby_id) do
    case DynamicSupervisor.start_child(supervisor(), {__MODULE__, lobby_id}) do
      {:error, {:already_started, pid}} -> {:ok, pid}
      started -> started
    end
  end

  # Never restarted by the supervisor: the next call does it, from the
  # checkpoint, on whichever node it lands.
  def child_spec(lobby_id) do
    %{
      id: __MODULE__,
      restart: :temporary,
      start: {GenServer, :start_link, [__MODULE__, lobby_id, [name: {:global, name(lobby_id)}]]}
    }
  end

  defp name(lobby_id), do: {__MODULE__, lobby_id}

  # ── The process ───────────────────────────────────────────────────────────

  # The supervisor starts one child at a time, so the database is read after.
  @impl true
  def init(lobby_id) do
    {:ok, %{lobby_id: lobby_id, duel: nil, timer: nil, deadline_at_ms: 0, pushes: 0},
     {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, match) do
    case Store.claim(match.lobby_id) do
      {:ok, %Duel{outcome: nil} = duel} -> {:noreply, match |> begin_round(duel) |> push()}
      # Written as over, then stopped before its lobby was closed.
      {:ok, _over} -> {:stop, :normal, close_lobby(match)}
      :none -> {:stop, :normal, match}
    end
  end

  @impl true
  def handle_call({:state, user_id}, _from, match), do: {:reply, view(match, user_id), match}

  def handle_call({:move, user_id, round, choice}, _from, match) do
    case Duel.move(match.duel, user_id, round, choice) do
      {:ok, duel} -> match |> advance(duel) |> reply(&view(&1, user_id))
      {:error, _reason} = error -> {:reply, error, match}
    end
  end

  def handle_call({:leave, user_id}, _from, match) do
    match |> advance(Duel.forfeit(match.duel, user_id)) |> reply(fn _match -> :ok end)
  end

  @impl true
  def handle_cast(:abandon, match), do: {:stop, :normal, match}

  # The timer names its round: one already in the mailbox when a move ended
  # that round finds a later one and does nothing.
  @impl true
  def handle_info({:time_up, round}, %{duel: %Duel{round: round}} = match) do
    case advance(match, Duel.time_up(match.duel)) do
      {:playing, match} -> {:noreply, match}
      {_over_or_superseded, match} -> {:stop, :normal, match}
    end
  end

  def handle_info({:time_up, _earlier_round}, match), do: {:noreply, match}

  # From the duel as it was to `duel`. A choice stays in memory; the end of a
  # round, or of the match, is written before anyone is told of it.
  defp advance(%{duel: duel} = match, duel), do: {:playing, match}

  defp advance(%{duel: %Duel{round: round}} = match, %Duel{round: round, outcome: nil} = duel),
    do: {:playing, push(%{match | duel: duel})}

  defp advance(match, duel) do
    case Store.save(match.lobby_id, duel) do
      {:ok, %Duel{outcome: nil} = duel} -> {:playing, match |> begin_round(duel) |> push()}
      {:ok, duel} -> {:over, %{match | duel: duel, deadline_at_ms: 0} |> push() |> close_lobby()}
      {:error, :superseded} -> {:superseded, match}
    end
  end

  defp reply({:playing, match}, answer), do: {:reply, answer.(match), match}
  defp reply({:over, match}, answer), do: {:stop, :normal, answer.(match), match}
  defp reply({:superseded, match}, _answer), do: {:stop, :normal, {:error, :try_again}, match}

  defp begin_round(match, duel) do
    if match.timer, do: Process.cancel_timer(match.timer)
    round_ms = Application.get_env(:example_turn_based, :round_ms, 15_000)

    %{
      match
      | duel: duel,
        pushes: 0,
        timer: Process.send_after(self(), {:time_up, duel.round}, round_ms),
        deadline_at_ms: System.system_time(:millisecond) + round_ms
    }
  end

  defp push(match) do
    match = %{match | pushes: match.pushes + 1}

    for user_id <- match.duel.players do
      Realtime.push_to_user(user_id, @event, player_view(match, user_id))
    end

    match
  end

  defp view(match, user_id) do
    if user_id in match.duel.players,
      do: {:ok, player_view(match, user_id)},
      else: {:error, :not_in_match}
  end

  defp player_view(match, user_id) do
    match.duel
    |> Duel.view(user_id)
    |> Map.merge(%{
      "lobby_id" => match.lobby_id,
      "version" => version(match),
      "deadline_at_ms" => match.deadline_at_ms
    })
  end

  # It only grows, also from one process to the next, so a client keeps the
  # highest it has seen: a push and a reply can arrive in either order. The
  # revision is the checkpoint's, not a clock's, and a round has two choices to
  # push, so the next revision is always above.
  defp version(match), do: match.duel.revision * 100 + match.pushes

  # The results outlive the lobby, and the players are free to queue again.
  defp close_lobby(match) do
    with %{} = lobby <- Lobbies.get_lobby(match.lobby_id), do: Lobbies.delete_lobby(lobby)
    match
  end
end
