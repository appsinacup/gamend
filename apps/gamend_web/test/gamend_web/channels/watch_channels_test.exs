defmodule GamendWeb.WatchChannelsTest do
  @moduledoc """
  The channels a player joins to watch something they are not part of: one
  tournament, one leaderboard, the quest catalogue.
  """
  use ExUnit.Case, async: false

  import Phoenix.ChannelTest

  alias Gamend.AccountsFixtures
  alias Gamend.Leaderboards
  alias Gamend.Quests
  alias Gamend.Tournaments
  alias GamendWeb.Auth.Guardian
  alias GamendWeb.UserSocket

  @endpoint GamendWeb.Endpoint

  setup tags do
    Gamend.DataCase.setup_sandbox(tags)
    :ok
  end

  defp join_as(user, topic) do
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    subscribe_and_join(socket, topic, %{})
  end

  defp watch!(topic) do
    {:ok, _reply, socket} = join_as(AccountsFixtures.user_fixture(), topic)
    # A channel that closes takes its test process with it otherwise.
    Process.unlink(socket.channel_pid)
    Process.monitor(socket.channel_pid)
    socket
  end

  defp assert_closed(socket) do
    pid = socket.channel_pid
    assert_receive {:DOWN, _ref, :process, ^pid, _reason}
  end

  defp unique(name), do: "#{name}-#{System.unique_integer([:positive])}"

  describe "tournament:<id>" do
    setup do
      {:ok, tournament} =
        Tournaments.create_tournament(%{
          slug: unique("cup"),
          title: "Cup",
          starts_at: DateTime.add(DateTime.utc_now(:second), 3600),
          round_window_sec: 600,
          bracket_size: 2
        })

      %{tournament: tournament, id: tournament.id, slug: tournament.slug}
    end

    test "a watcher who is not entered sees entries, the draw and results",
         %{tournament: tournament, id: id, slug: slug} do
      watch!("tournament:#{id}")
      [a, b] = for _ <- 1..2, do: AccountsFixtures.user_fixture()

      {:ok, _} = Tournaments.join_tournament(a, tournament)

      assert_push "updated", %{
        tournament_id: ^id,
        slug: ^slug,
        state: "registration",
        entry_count: 1
      }

      {:ok, _} = Tournaments.join_tournament(b, tournament)
      assert_push "updated", %{entry_count: 2}
      {:ok, _} = Tournaments.leave_tournament(b, tournament)
      assert_push "updated", %{entry_count: 1}
      {:ok, _} = Tournaments.join_tournament(b, tournament)

      {:ok, due} =
        Tournaments.update_tournament(tournament, %{starts_at: DateTime.utc_now(:second)})

      Tournaments.advance_lifecycle(due)
      assert_push "updated", %{state: "running", entry_count: 2}

      [match] = Tournaments.list_matches(id)
      {:ok, _} = Tournaments.resolve_match(match.id, match.a_entry_id)

      assert_push "match_resolved", payload
      assert payload.match_id == match.id
      assert payload.winner_entry_id == match.a_entry_id
      assert_push "updated", %{state: "finished"}

      # An entrant's own events are the user channel's.
      refute_push "tournament_updated", _
    end

    test "an edit its payload does not show is told too", %{tournament: tournament, id: id} do
      watch!("tournament:#{id}")

      for title <- ["Summer Cup", "Winter Cup"] do
        {:ok, _} = Tournaments.update_tournament(tournament, %{title: title})
        assert_push "updated", %{tournament_id: ^id, entry_count: 0}
      end
    end

    test "deleting it is told and closes the channel", %{tournament: tournament, id: id} do
      socket = watch!("tournament:#{id}")
      {:ok, _} = Tournaments.delete_tournament(tournament)
      assert_push "deleted", %{tournament_id: ^id}
      assert_closed(socket)
    end
  end

  describe "leaderboard:<id>" do
    setup do
      {:ok, board} = Leaderboards.create_leaderboard(%{slug: unique("board"), title: "Board"})
      {:ok, other} = Leaderboards.create_leaderboard(%{slug: unique("other"), title: "Other"})
      %{board: board, other: other}
    end

    test "says the scores changed, and carries none", %{board: board, other: other} do
      watch!("leaderboard:#{board.id}")
      player = AccountsFixtures.user_fixture()

      {:ok, _} = Leaderboards.submit_score(other.id, player.id, 5)
      refute_push "records_changed", _

      {:ok, record} = Leaderboards.submit_score(board.id, player.id, 5)
      assert_push "records_changed", payload
      assert payload == %{leaderboard_id: board.id, slug: board.slug}

      {:ok, _} = Leaderboards.delete_record(record)
      assert_push "records_changed", _
    end

    test "says it was edited, ended and deleted", %{board: board} do
      socket = watch!("leaderboard:#{board.id}")
      id = board.id

      {:ok, board} = Leaderboards.update_leaderboard(board, %{title: "Renamed"})
      assert_push "updated", %{leaderboard_id: ^id}
      {:ok, board} = Leaderboards.end_leaderboard(board)
      assert_push "updated", %{leaderboard_id: ^id}

      {:ok, _} = Leaderboards.delete_leaderboard(board)
      assert_push "deleted", %{leaderboard_id: ^id}
      assert_closed(socket)
    end
  end

  describe "quests" do
    test "a burst of edits is one event, and another player's progress is never sent" do
      watch!("quests")
      player = AccountsFixtures.user_fixture()
      key = unique("quest")

      {:ok, quest} =
        Quests.create_quest(%{
          key: key,
          title: "Quest",
          objectives: [%{"event" => key, "target" => 1}]
        })

      {:ok, _} = Quests.update_quest(quest, %{title: "Renamed"})

      assert_push "quests_changed", payload, 2_000
      assert payload == %{}
      refute_push "quests_changed", _

      Quests.report_event(player.id, key, 1, %{})
      refute_push _, _
    end
  end

  test "an id that names nothing, or a slug, is not found" do
    {:ok, board} = Leaderboards.create_leaderboard(%{slug: unique("slugged"), title: "Board"})
    user = AccountsFixtures.user_fixture()

    for topic <- [
          "tournament:#{Ecto.UUID.generate()}",
          "tournament:nope",
          "leaderboard:#{Ecto.UUID.generate()}",
          "leaderboard:#{board.slug}"
        ] do
      assert {:error, %{reason: "not_found"}} = join_as(user, topic)
    end
  end

  test "a banned account joins none of them" do
    {:ok, board} = Leaderboards.create_leaderboard(%{slug: unique("banned"), title: "Board"})
    # The first account is an admin, who cannot be banned.
    _admin = AccountsFixtures.user_fixture()
    user = AccountsFixtures.user_fixture()
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    {:ok, _} = Gamend.Bans.ban(:account, user.id)

    for topic <- ["quests", "leaderboard:#{board.id}"],
        do: assert({:error, %{reason: "account_banned"}} = subscribe_and_join(socket, topic, %{}))
  end
end
