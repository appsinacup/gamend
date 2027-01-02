defmodule GamendWeb.PlayerWindowTest do
  @moduledoc """
  Another player's window on a leaderboard (`GamendWeb.PlayerWindow`): their
  row opens it for a signed-in reader, who can ask to be their friend, report
  them and block them; a blocked player's row has no name, and Unblock.
  """
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.AccountsFixtures
  alias Gamend.Friends
  alias Gamend.Leaderboards
  alias Gamend.Reports

  setup %{conn: conn} do
    {:ok, board} =
      Leaderboards.create_leaderboard(%{
        slug: "players_#{System.unique_integer([:positive])}",
        title: "Players"
      })

    me = AccountsFixtures.named_user_fixture("Reader")
    other = AccountsFixtures.named_user_fixture("Lucia")
    Leaderboards.submit_score(board.id, me.id, 100)
    Leaderboards.submit_score(board.id, other.id, 200)

    %{conn: conn, board: board, me: me, other: other}
  end

  defp row(other), do: "button[phx-click=player][phx-value-id='#{other.id}']"

  test "a visitor's rows open nothing", %{conn: conn, board: board} do
    {:ok, view, html} = live(conn, ~p"/leaderboards/#{board.slug}")

    assert html =~ "Lucia"
    refute has_element?(view, "button[phx-click=player]")
  end

  test "another player's row opens their card; the reader's own does not",
       %{conn: conn, board: board, me: me, other: other} do
    {:ok, view, _html} = conn |> log_in_user(me) |> live(~p"/leaderboards/#{board.slug}")

    refute has_element?(view, row(me))
    refute has_element?(view, "#player-window [role=dialog]")

    view |> element(row(other)) |> render_click()

    assert has_element?(view, "#player-window [data-step=card]", "Lucia")
    assert has_element?(view, "#player-window button", "Add friend")

    view |> element("#player-window button[phx-click=befriend]") |> render_click()

    assert has_element?(view, "#player-window", "Request sent")
    assert Friends.standing(me.id, other.id) == "sent"

    view |> element("#player-window .pop-head button") |> render_click()
    refute has_element?(view, "#player-window [role=dialog]")
  end

  test "a report is filed and Block offered after it",
       %{conn: conn, board: board, me: me, other: other} do
    {:ok, view, _html} = conn |> log_in_user(me) |> live(~p"/leaderboards/#{board.slug}")

    view |> element(row(other)) |> render_click()
    view |> element("#player-window button[phx-value-to=report]") |> render_click()

    assert has_element?(view, "#player-window-report button[type=submit][disabled]")

    # Something else needs its words.
    view |> form("#player-window-report", %{topic: "other", description: ""}) |> render_submit()
    assert has_element?(view, "#player-window [role=alert]")
    assert Reports.count() == 0

    view
    |> form("#player-window-report", %{topic: "offensive_name", description: ""})
    |> render_submit()

    assert has_element?(view, "#player-window [data-step=sent]")
    assert [report] = Reports.list()
    assert report.kind == "player"
    assert report.topic == "offensive_name"
    assert report.user_id == me.id
    assert Reports.player_id(report) == other.id

    assert has_element?(view, "#player-window button[phx-value-to=block]")
  end

  test "a block hides who the row is, and Unblock brings them back",
       %{conn: conn, board: board, me: me, other: other} do
    {:ok, view, _html} = conn |> log_in_user(me) |> live(~p"/leaderboards/#{board.slug}")

    view |> element(row(other)) |> render_click()
    view |> element("#player-window button[phx-value-to=block]") |> render_click()
    assert has_element?(view, "#player-window [data-step=block]", "Block Lucia?")

    view |> element("#player-window button[phx-click=block]") |> render_click()

    refute has_element?(view, "#player-window [role=dialog]")
    assert Friends.standing(me.id, other.id) == "blocked"
    assert has_element?(view, row(other), "Blocked player")
    refute render(view) =~ "Lucia"

    # Their row still opens: one card, Unblock.
    view |> element(row(other)) |> render_click()
    refute has_element?(view, "#player-window button[phx-value-to=report]")
    view |> element("#player-window button[phx-click=unblock]") |> render_click()

    assert Friends.standing(me.id, other.id) == "none"
    assert has_element?(view, row(other), "Lucia")
  end

  test "the player who was blocked still sees the row", %{
    conn: conn,
    board: board,
    me: me,
    other: other
  } do
    {:ok, _block} = Friends.block_user(me, other.id)

    {:ok, view, _html} = conn |> log_in_user(other) |> live(~p"/leaderboards/#{board.slug}")

    assert has_element?(view, row(me), "Reader")
  end
end
