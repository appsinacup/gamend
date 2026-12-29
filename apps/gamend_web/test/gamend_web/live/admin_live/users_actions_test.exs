defmodule GamendWeb.AdminLive.UsersActionsTest do
  # The admin users page's controls the listing tests did not press: sorting
  # (a second press flips it), clearing a search, page size, select all, and
  # a user's panel, opened by their row: their sessions revoked one at a
  # time or all at once, a deletion they asked for cancelled, password
  # sign-in unlocked.
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Repo

  setup do
    admin = AccountsFixtures.user_fixture()
    {:ok, admin} = admin |> User.admin_changeset(%{"is_admin" => true}) |> Repo.update()
    player = AccountsFixtures.user_fixture()
    %{admin: admin, player: player}
  end

  defp page(conn, admin) do
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")
    view
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  test "a user's row opens their panel; it links nowhere else", %{
    conn: conn,
    admin: admin,
    player: player
  } do
    {:ok, player} =
      player |> Ecto.Changeset.change(profile_url: "https://cdn.example/a.png") |> Repo.update()

    view = page(conn, admin)
    refute has_element?(view, "#user-#{player.id} a[href='https://cdn.example/a.png']")
    refute has_element?(view, "#user-#{player.id} button", "Edit")

    view |> element("#user-#{player.id}") |> render_click()
    assert assigns(view).selected_user.id == player.id
  end

  test "a column sorts descending, and a second press ascending", %{conn: conn, admin: admin} do
    view = page(conn, admin)
    render_click(view, "sort_users", %{"field" => "email"})
    assert {assigns(view).sort_field, assigns(view).sort_dir} == {"email", "desc"}
    render_click(view, "sort_users", %{"field" => "email"})
    assert assigns(view).sort_dir == "asc"
    render_click(view, "sort_users", %{"field" => "inserted_at"})
    assert assigns(view).sort_dir == "desc"
  end

  test "a search cleared lists everyone again, page one", %{
    conn: conn,
    admin: admin,
    player: player
  } do
    view = page(conn, admin)
    render_change(view, "search_users", %{"q" => "nobody-matches-this"})
    assert assigns(view).recent_users == []

    render_click(view, "clear_search", %{})
    assert assigns(view).search_query == ""
    assert Enum.any?(assigns(view).recent_users, &(&1.id == player.id))
  end

  test "page size, the pager, and select all", %{conn: conn, admin: admin} do
    view = page(conn, admin)
    render_click(view, "admin_users_page_size", %{"size" => "50"})
    assert assigns(view).users_page_size == 50
    render_click(view, "admin_users_prev", %{})
    assert assigns(view).users_page == 1

    render_click(view, "toggle_select_all", %{})
    assert MapSet.size(assigns(view).selected_ids) == length(assigns(view).recent_users)
    render_click(view, "toggle_select_all", %{})
    assert MapSet.size(assigns(view).selected_ids) == 0
  end

  test "a user's sessions are revoked one at a time, then all at once", %{
    conn: conn,
    admin: admin,
    player: player
  } do
    _ = Accounts.generate_user_session_token(player)
    _ = Accounts.generate_user_session_token(player)
    view = page(conn, admin)

    render_click(view, "edit_user", %{"id" => player.id})
    [first | _] = assigns(view).user_tokens
    render_click(view, "revoke_token", %{"id" => first.id})
    assert length(assigns(view).user_tokens) == 1

    render_click(view, "revoke_all_sessions", %{"user-id" => player.id})
    assert assigns(view).user_tokens == []

    render_click(view, "cancel_edit", %{})
    assert assigns(view).selected_user == nil
  end

  test "a deletion the player asked for is cancelled; sign-in is unlocked", %{
    conn: conn,
    admin: admin,
    player: player
  } do
    later = DateTime.utc_now(:second) |> DateTime.add(7, :day)
    player |> Ecto.Changeset.change(deletion_scheduled_at: later) |> Repo.update!()
    view = page(conn, admin)
    render_click(view, "edit_user", %{"id" => player.id})
    assert has_element?(view, ~s([phx-click="cancel_user_deletion"]))

    render_click(view, "cancel_user_deletion", %{"id" => player.id})
    refute Repo.reload(player).deletion_scheduled_at

    render_click(view, "unlock_login", %{"id" => player.id})
    refute assigns(view).login_locked
  end

  test "a user's tokens are paged; every one still counts", %{
    conn: conn,
    admin: admin,
    player: player
  } do
    for _ <- 1..26, do: Accounts.generate_user_session_token(player)

    view = page(conn, admin)
    render_click(view, "edit_user", %{"id" => player.id})
    total = assigns(view).tokens_count
    assert total >= 26
    assert length(assigns(view).shown_tokens) == 25

    view |> element("button[phx-click='tokens_next_page']") |> render_click()
    assert length(assigns(view).shown_tokens) == total - 25
  end
end
