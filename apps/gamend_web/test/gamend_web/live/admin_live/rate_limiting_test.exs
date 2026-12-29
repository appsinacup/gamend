defmodule GamendWeb.AdminLive.RateLimitingTest do
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Bans
  alias Gamend.Repo
  alias GamendWeb.Plugs.IpBan

  # TEST-NET-3: never a real client, so a ban here cannot shut out the suite.
  @ip "203.0.113.77"

  setup do
    Bans.Cache.init_table()
    on_exit(fn -> :ets.delete_all_objects(:bans) end)

    admin = AccountsFixtures.user_fixture()
    {:ok, admin} = admin |> User.admin_changeset(%{"is_admin" => true}) |> Repo.update()
    %{admin: admin}
  end

  defp page(conn, admin) do
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/rate_limiting")
    view
  end

  test "IP bans are placed on the bans page, which it links to", %{conn: conn, admin: admin} do
    view = page(conn, admin)

    assert has_element?(view, ~s(a[href="/admin/bans?kind=ip"]))
    refute has_element?(view, "#ban-ip-form")
  end

  test "the page refreshes its numbers on its timer", %{conn: conn, admin: admin} do
    view = page(conn, admin)

    IpBan.ban(@ip, expires_at: Bans.expires_after(:timer.hours(1)))
    send(view.pid, :refresh)

    assert has_element?(view, "#rate-limiting-ip-bans", "#{length(Bans.list_active(:ip))}")
    send(view.pid, :something_else)
    assert render(view)
  end

  describe "the usage table" do
    @table GamendWeb.RateLimit.ETS

    setup do
      :ets.delete_all_objects(@table)
      on_exit(fn -> :ets.delete_all_objects(@table) end)

      expires = System.system_time(:millisecond) + :timer.hours(1)

      # Highest usage first, so the address ending in 1 leads.
      :ets.insert(
        @table,
        for(
          n <- 1..260,
          do: {{"general:198.51.#{div(n, 256)}.#{rem(n, 256)}", 1}, 9_000 - n, expires}
        )
      )

      :ok
    end

    defp rows(view) do
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#rate-limiting-usage tbody tr[id^='usage-']")
      |> Enum.count()
    end

    test "draws a page of the tracked addresses, never all of them", %{conn: conn, admin: admin} do
      view = page(conn, admin)

      assert rows(view) == 25
      assert has_element?(view, "[id='usage-general-198.51.0.1']")
      # What every address adds up to still counts them all.
      assert :sys.get_state(view.pid).socket.assigns.rate_stats.by_type["general"].count >= 260

      view |> element("button[phx-click='next_page']") |> render_click()
      assert rows(view) == 25
      refute has_element?(view, "[id='usage-general-198.51.0.1']")
      assert has_element?(view, "[id='usage-general-198.51.0.26']")

      # The timer's refresh keeps the reader's page.
      send(view.pid, :refresh)
      assert has_element?(view, "[id='usage-general-198.51.0.26']")

      view |> element("#page_size-form") |> render_change(%{"size" => "100"})
      assert rows(view) == 100
      assert has_element?(view, "[id='usage-general-198.51.0.1']")
    end

    test "a page past the last one, or counters that ran out, is the last page", ctx do
      {:ok, view, _html} =
        ctx.conn |> log_in_user(ctx.admin) |> live(~p"/admin/rate_limiting?page=999")

      assert rows(view) > 0

      :ets.delete_all_objects(@table)
      send(view.pid, :refresh)
      assert rows(view) == 0
      assert :sys.get_state(view.pid).socket.assigns.page == 1
    end
  end
end
