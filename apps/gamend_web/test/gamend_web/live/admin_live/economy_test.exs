defmodule GamendWeb.AdminLive.EconomyTest do
  use GamendWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Economy
  alias Gamend.Inventory
  alias Gamend.Repo

  defp admin_conn(conn) do
    admin = AccountsFixtures.user_fixture()
    {:ok, admin} = admin |> User.admin_changeset(%{"is_admin" => true}) |> Repo.update()
    log_in_user(conn, admin)
  end

  test "economy admin deep-links to a user's wallet/items via ?user_id=", %{conn: conn} do
    conn = admin_conn(conn)
    u1 = AccountsFixtures.user_fixture()
    u2 = AccountsFixtures.user_fixture()

    {:ok, _} = Economy.grant(u1.id, "gold", 111, reason: "t")
    {:ok, _} = Economy.grant(u2.id, "gold", 222, reason: "t")
    {:ok, _} = Inventory.grant_item(u1.id, "mine_potion", 7)
    {:ok, _} = Inventory.grant_item(u2.id, "their_sword", 9)

    {:ok, _lv, html} = live(conn, ~p"/admin/economy?user_id=#{u1.id}")

    # Filtered to u1: their balance and item show, the other user's do not.
    # Balances are matched tag-bounded (>NNN<) so they can't collide with the
    # digits in a rendered username (fixtures auto-generate "word-NNNN" names).
    assert html =~ ">111<"
    refute html =~ ">222<"
    assert html =~ "mine_potion"
    refute html =~ "their_sword"
  end

  test "items and the ledger each have their own pages", %{conn: conn} do
    conn = admin_conn(conn)
    user = AccountsFixtures.user_fixture()

    for n <- 1..21 do
      {:ok, _} = Inventory.grant_item(user.id, "item_#{String.pad_leading("#{n}", 2, "0")}", 1)
      {:ok, _} = Economy.grant(user.id, "gold", n, reason: "t")
    end

    {:ok, view, _html} = live(conn, ~p"/admin/economy?user_id=#{user.id}")
    assigns = fn -> :sys.get_state(view.pid).socket.assigns end
    assert {length(assigns.().items), length(assigns.().ledger)} == {20, 20}

    view |> element("button[phx-click='items_next_page']") |> render_click()
    assert [%{item: "item_21"}] = assigns.().items
    assert length(assigns.().ledger) == 20

    view |> element("button[phx-click='ledger_next_page']") |> render_click()
    assert [%{delta: 1}] = assigns.().ledger
    assert [%{item: "item_21"}] = assigns.().items

    {:ok, view, _html} = live(conn, ~p"/admin/analytics/people?user=#{user.id}&ledger-page=9")
    assert :sys.get_state(view.pid).socket.assigns.ledger_page == 1
  end
end
