defmodule Gamend.Hooks.ExampleTurnBasedTest do
  @moduledoc """
  The example plugin the turn-based matches guide is written around, built and
  loaded as a server loads it, against the real contexts.
  """
  # Points the plugin manager at a temporary plugins directory: process-global.
  use Gamend.DataCase, async: false

  import ExUnit.CaptureIO

  alias Gamend.AccountsFixtures
  alias Gamend.Hooks
  alias Gamend.Hooks.PluginBuilder
  alias Gamend.Hooks.PluginManager
  alias Gamend.KV
  alias Gamend.Lobbies
  alias Gamend.Results
  alias Gamend.SettingsHelpers

  @moduletag :tmp_dir

  @plugin "example_turn_based"
  @key "example_duel"
  @source Path.expand("../../../../../modules/plugins_examples/#{@plugin}", __DIR__)
  # Loaded at run time, so nothing here may name them at compile time.
  @match Module.concat([Gamend.Modules.ExampleTurnBased, Match])
  @store Module.concat([Gamend.Modules.ExampleTurnBased, Store])
  @duel Module.concat([Gamend.Modules.ExampleTurnBased, Duel])
  # Built and loaded by setup, after this file is compiled.
  @compile {:no_warn_undefined, [@store, @duel]}

  setup %{tmp_dir: tmp_dir} do
    root = Path.join(tmp_dir, "plugins")
    dir = Path.join(root, @plugin)
    File.mkdir_p!(dir)
    for part <- ["mix.exs", "lib"], do: File.cp_r!(Path.join(@source, part), Path.join(dir, part))

    SettingsHelpers.put(:gamend_core, Gamend.ContentSettings, :plugins_dir, root)

    on_exit(fn ->
      SettingsHelpers.delete(:gamend_core, Gamend.ContentSettings, :plugins_dir)
      _ = PluginManager.reload()
    end)

    {{:ok, built}, _stderr} =
      with_io(:stderr, fn -> PluginBuilder.build(@plugin, mode: :in_process) end)

    assert built.ok?, inspect(built.steps)
    _ = PluginManager.reload()
    assert {:ok, %{status: :ok}} = PluginManager.lookup(@plugin)

    a = AccountsFixtures.user_fixture()
    b = AccountsFixtures.user_fixture()
    {:ok, lobby} = Lobbies.create_lobby(%{title: "duel", hostless: true, max_users: 2})
    {:ok, _} = Lobbies.join_lobby(a, lobby.id)
    {:ok, _} = Lobbies.join_lobby(b, lobby.id)

    %{a: a, b: b, lobby: lobby}
  end

  defp start_match(%{a: a, b: b, lobby: lobby}, round_ms \\ 60_000) do
    Application.put_env(:example_turn_based, :round_ms, round_ms)
    for user <- [a, b], do: Phoenix.PubSub.subscribe(Gamend.PubSub, "user:#{user.id}")

    tickets = for user <- [a, b], do: %{match_params: %{"mode" => "duel"}, user_id: user.id}
    Hooks.internal_call(:after_matchmaking_matched, [tickets, lobby.id])
    pid = match_pid(lobby)
    assert is_pid(pid)
    pid
  end

  defp match_pid(lobby), do: :global.whereis_name({@match, lobby.id})

  defp call(user, fun, args \\ []) do
    caller = Gamend.Accounts.get_user(user.id)
    PluginManager.call_rpc(@plugin, fun, args, caller: caller)
  end

  defp move(user, round, choice), do: call(user, "duel_move", [round, choice])

  defp result(user), do: Results.list(%{user_id: user.id, kind: @key}) |> List.first()

  defp events(user) do
    for event <- Results.events(result(user).id), do: {event.key, event.value, event.metadata}
  end

  defp outcome(user), do: user |> events() |> List.last()

  defp wait_down(pid) do
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 5_000
    reason
  end

  test "a match is played to its end, recorded once, and frees its players", ctx do
    %{a: a, b: b, lobby: lobby} = ctx
    pid = start_match(ctx)

    assert {:ok, _} = move(a, 1, "rock")
    assert {:ok, %{"round" => 2}} = move(b, 1, "scissors")
    assert {:ok, _} = move(a, 2, "paper")
    assert {:ok, view} = move(b, 2, "rock")
    wait_down(pid)

    assert view["outcome"] == %{"reason" => "score", "winner" => a.id}
    assert view["score"] == %{a.id => 2, b.id => 0}

    assert %{status: "ended"} = result(a)
    assert %{status: "ended"} = result(b)
    assert [{"round", 1.0, _}, {"round", 1.0, _}, {"outcome", 1.0, _}] = events(a)
    assert [{"round", +0.0, _}, {"round", +0.0, _}, {"outcome", +0.0, _}] = events(b)

    assert Lobbies.get_lobby(lobby.id) == nil
    assert KV.get(@key, lobby_id: lobby.id) == :error
    assert Gamend.Accounts.get_user(a.id).lobby_id == nil
    assert {:error, :no_match} = call(a, "duel_state")
  end

  test "a choice is hidden from the opponent until the round is over", ctx do
    %{a: a, b: b, lobby: lobby} = ctx
    start_match(ctx)

    assert {:ok, %{"your_choice" => "rock"}} = move(a, 1, "rock")

    assert {:ok, %{"opponent_chose" => true, "your_choice" => ""} = view} = call(b, "duel_state")
    refute inspect(view) =~ "rock"

    # Nor in a view pushed to them.
    pushed = for %{"opponent_chose" => true} = view <- pushes(), do: view
    assert pushed != []
    refute inspect(pushed) =~ "rock"

    # Nor readable as the row behind it.
    {:ok, %{value: stored}} = KV.get(@key, lobby_id: lobby.id)
    refute inspect(stored) =~ "rock"

    assert {:ok, :server_only} =
             Hooks.internal_call(:before_kv_get, [@key, [lobby_id: lobby.id]], caller: b)

    assert {:ok, %{"last_round" => %{"choices" => choices}}} = move(b, 1, "paper")
    assert choices == %{a.id => "rock", b.id => "paper"}
  end

  defp pushes do
    receive do
      {:plugin_event, "example_duel_state", view} -> [view | pushes()]
      _other -> pushes()
    after
      0 -> []
    end
  end

  test "late, changed and foreign moves are refused; the same move again is not", ctx do
    %{a: a, b: b} = ctx
    start_match(ctx)

    assert {:ok, _} = move(a, 1, "rock")
    assert {:ok, _} = move(a, 1, "rock")
    assert {:error, :already_chosen} = move(a, 1, "paper")
    assert {:error, :invalid_choice} = move(b, 1, "lizard")
    assert {:ok, _} = move(b, 1, "rock")
    assert {:error, :stale_round} = move(a, 1, "rock")
    assert {:error, :no_match} = call(AccountsFixtures.user_fixture(), "duel_state")
  end

  test "moves sent together are taken in turn", ctx do
    %{a: a, b: b} = ctx
    start_match(ctx)

    answers =
      [{a, "rock"}, {b, "scissors"}, {a, "rock"}, {b, "scissors"}]
      |> Enum.map(fn {user, choice} -> Task.async(fn -> move(user, 1, choice) end) end)
      |> Task.await_many()

    assert Enum.all?(answers, &(match?({:ok, _}, &1) or &1 == {:error, :stale_round}))
    assert {:ok, %{"round" => 2, "score" => score}} = call(a, "duel_state")
    assert score == %{a.id => 1, b.id => 0}
  end

  test "the clock ends a round: who chose wins it", ctx do
    %{a: a} = ctx
    pid = start_match(ctx)
    assert {:ok, _} = move(a, 1, "rock")
    send(pid, {:time_up, 1})
    # One that was already on its way as the round ended.
    send(pid, {:time_up, 1})

    assert {:ok, %{"round" => 2, "score" => score}} = call(a, "duel_state")
    assert score[a.id] == 1
  end

  test "two rounds nobody plays end the match for nobody", ctx do
    %{a: a, b: b, lobby: lobby} = ctx
    wait_down(start_match(ctx, 20))

    assert {"outcome", +0.0, %{"reason" => "void"}} = outcome(a)
    assert {"outcome", +0.0, %{"reason" => "void"}} = outcome(b)
    assert Lobbies.get_lobby(lobby.id) == nil
  end

  test "leaving gives the match to the other player", ctx do
    %{a: a, b: b} = ctx
    pid = start_match(ctx)
    ref = Process.monitor(pid)
    {:ok, _} = Lobbies.leave_lobby(Gamend.Accounts.get_user(a.id))
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000

    assert {"outcome", 1.0, %{"reason" => "forfeit"}} = outcome(b)
    assert {"outcome", +0.0, _} = outcome(a)
  end

  test "a deleted lobby stops its match and closes its results", ctx do
    %{a: a, b: b, lobby: lobby} = ctx
    pid = start_match(ctx)
    ref = Process.monitor(pid)
    {:ok, _} = Lobbies.delete_lobby(Lobbies.get_lobby(lobby.id))
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000

    for user <- [a, b] do
      assert %{status: "ended"} = result(user)
      assert {"outcome", _, %{"reason" => "void"}} = outcome(user)
    end
  end

  test "a match whose process died goes on from the start of its round", ctx do
    %{a: a, b: b} = ctx
    pid = start_match(ctx)
    {:ok, _} = move(a, 1, "rock")
    {:ok, %{"version" => version}} = move(b, 1, "scissors")
    {:ok, %{"version" => last_seen}} = move(a, 2, "rock")
    assert last_seen > version

    Process.exit(pid, :kill)
    assert wait_down(pid) in [:killed, :noproc]

    assert {:ok, view} = call(b, "duel_state")
    assert %{"round" => 2, "opponent_chose" => false} = view
    assert view["score"] == %{a.id => 1, b.id => 0}
    assert view["version"] > last_seen

    {:ok, _} = move(a, 2, "rock")
    assert {:ok, %{"outcome" => %{"winner" => winner}}} = move(b, 2, "scissors")
    assert winner == a.id
    assert length(events(a)) == 3
  end

  test "a second process for the same match cannot write over the first", ctx do
    %{a: a, lobby: lobby} = ctx
    start_match(ctx)

    {:ok, seen_by_both} = @store.claim(lobby.id)
    ahead = @duel.time_up(seen_by_both)
    ends = @duel.forfeit(seen_by_both, a.id)

    assert {:ok, _} = @store.save(lobby.id, ahead)
    assert {:error, :superseded} = @store.save(lobby.id, ends)
    assert %{status: "open"} = result(a)

    # The process that fell behind steps aside, and the next call reads on.
    {:ok, _} = move(a, 1, "rock")
    pid = match_pid(lobby)
    send(pid, {:time_up, 1})
    wait_down(pid)
    assert {:ok, %{"round" => 2}} = call(a, "duel_state")
  end

  test "other lobbies start no match", ctx do
    {:ok, other} = Lobbies.create_lobby(%{title: "other", hostless: true})
    {:ok, _} = Lobbies.join_lobby(AccountsFixtures.user_fixture(), other.id)
    Hooks.internal_call(:after_lobby_leave, [ctx.a, other])
    assert match_pid(other) == :undefined
  end
end
