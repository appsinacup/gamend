defmodule GamendWeb.AdminLive.TournamentsDetailTest do
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Repo
  alias Gamend.Tournaments
  alias Gamend.Tournaments.Bracket

  setup %{conn: conn} do
    user = AccountsFixtures.user_fixture()
    {:ok, admin} = Accounts.update_user(user, %{is_admin: true, display_name: "Boss Admin"})
    %{conn: log_in_user(conn, admin)}
  end

  defp tournament_with(n) do
    {:ok, t} =
      Tournaments.create_tournament(%{
        slug: "admin-cup-#{System.unique_integer([:positive])}",
        title: "Admin Cup",
        starts_at: DateTime.add(DateTime.utc_now(:second), 3600),
        round_window_sec: 600,
        bracket_size: 4
      })

    for i <- 1..n//1 do
      u = AccountsFixtures.user_fixture()
      {:ok, u} = Accounts.update_user(u, %{display_name: "Player #{i}"})
      {:ok, _} = Tournaments.join_tournament(u, Tournaments.advance_lifecycle(t))
    end

    t
  end

  test "detail shows player names, not raw ids", %{conn: conn} do
    t = tournament_with(3)
    {:ok, view, _html} = live(conn, ~p"/admin/tournaments")

    html =
      view |> element("tr[phx-click='open_detail'][phx-value-id='#{t.id}']") |> render_click()

    assert html =~ "Player 1"
    assert html =~ "Entries (3)"
  end

  test "entries paginate beyond one page", %{conn: conn} do
    t = tournament_with(27)
    {:ok, view, _html} = live(conn, ~p"/admin/tournaments")

    html =
      view |> element("tr[phx-click='open_detail'][phx-value-id='#{t.id}']") |> render_click()

    assert html =~ "Entries (27)"
    assert html =~ "1 / 2 (27)"

    html = view |> element("button[phx-click='detail_next']") |> render_click()
    assert html =~ "2 / 2 (27)"
  end

  test "matches are shown per bracket with a picker and tree link", %{conn: conn} do
    t = tournament_with(4)
    {:ok, t} = Tournaments.update_tournament(t, %{starts_at: DateTime.utc_now(:second)})
    t = Tournaments.advance_lifecycle(t)
    assert t.state == "running"

    {:ok, view, _html} = live(conn, ~p"/admin/tournaments")

    html =
      view |> element("tr[phx-click='open_detail'][phx-value-id='#{t.id}']") |> render_click()

    assert html =~ "Matches — bracket 1"
    assert html =~ "View bracket tree"
    assert html =~ ~p"/tournaments/#{t.id}/brackets/0"
    # names, not uuids, in match rows
    assert html =~ "Player "
  end

  describe "with more brackets than one page" do
    setup do
      %{many: tournament_with_brackets(60), few: tournament_with_brackets(2)}
    end

    test "the buttons page, and the selected bracket stays", %{conn: conn, many: t} do
      {:ok, view, _html} = live(conn, ~p"/admin/tournaments")
      open(view, t)

      assert bracket_buttons(view) == Enum.to_list(0..24)
      refute has_element?(view, "button[phx-click='brackets_prev']:not([disabled])")

      view |> element("button[phx-click='brackets_next']") |> render_click()
      assert bracket_buttons(view) == Enum.to_list(25..49)
      assert has_element?(view, "a[href='/tournaments/#{t.id}/brackets/0']")

      view |> element("button[phx-value-index='30']") |> render_click()
      assert bracket_buttons(view) == Enum.to_list(25..49)
      assert has_element?(view, "button.btn-primary[phx-value-index='30']")

      view |> element("button[phx-click='brackets_next']") |> render_click()
      assert bracket_buttons(view) == Enum.to_list(50..59)
      assert has_element?(view, "a[href='/tournaments/#{t.id}/brackets/30']")

      # Past the last page by hand: it stays on the last.
      render_click(view, "brackets_next", %{})
      assert bracket_buttons(view) == Enum.to_list(50..59)
    end

    test "a link to a bracket opens on its page", %{conn: conn, many: t} do
      {:ok, view, _html} = live(conn, ~p"/admin/tournaments?open=#{t.id}&bracket=55")

      assert bracket_buttons(view) == Enum.to_list(50..59)
      assert has_element?(view, "button.btn-primary[phx-value-index='55']")
    end

    test "another tournament opens on its own first bracket", %{conn: conn, many: t, few: few} do
      {:ok, view, _html} = live(conn, ~p"/admin/tournaments?open=#{t.id}&bracket=55")
      open(view, few)

      assert bracket_buttons(view) == [0, 1]
      assert has_element?(view, "button.btn-primary[phx-value-index='0']")
      refute has_element?(view, "button[phx-click='brackets_next']")
    end
  end

  defp open(view, t) do
    view |> element("tr[phx-click='open_detail'][phx-value-id='#{t.id}']") |> render_click()
  end

  defp bracket_buttons(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("button[phx-click='select_bracket']")
    |> LazyHTML.attribute("phx-value-index")
    |> Enum.map(&String.to_integer/1)
  end

  # The rows alone: a field that draws 60 brackets is not what is tested.
  defp tournament_with_brackets(count) do
    t = tournament_with(0)

    for index <- 0..(count - 1) do
      %Bracket{}
      |> Bracket.changeset(%{tournament_id: t.id, index: index, size: 4})
      |> Repo.insert!()
    end

    t
  end
end
