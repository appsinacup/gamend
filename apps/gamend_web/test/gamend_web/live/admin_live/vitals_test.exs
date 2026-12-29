defmodule GamendWeb.AdminLive.VitalsTest do
  use GamendWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Gamend.AccountsFixtures
  alias Gamend.ClientLogs
  alias Gamend.SettingsHelpers

  setup %{conn: conn} do
    SettingsHelpers.put(:gamend_core, ClientLogs, :enabled, true)
    on_exit(fn -> SettingsHelpers.delete(:gamend_core, ClientLogs, :enabled) end)

    user = AccountsFixtures.user_fixture()
    {:ok, admin} = Gamend.Accounts.update_user(user, %{is_admin: true})
    %{conn: log_in_user(conn, admin)}
  end

  defp send_run(device, platform, entries) do
    payload = %{
      "session" => %{
        "client_session_id" => "vitals-" <> Base.encode16(:crypto.strong_rand_bytes(8)),
        "device_id" => device,
        "platform" => platform,
        "app_version" => "3.1.0"
      },
      "entries" =>
        Enum.map(entries, fn {screen, message} ->
          %{"category" => "vitals", "screen" => screen, "message" => message}
        end)
    }

    {{:ok, _}, _log} = with_log(fn -> ClientLogs.ingest(payload) end)
  end

  test "ranks devices by p95 and screens by opening, filtered by platform", %{conn: conn} do
    send_run("phone-slow", "android", [
      {"home", "frames n=200 p50=9 p95=48.5 p99=80 max=120 over16=40 over33=12"},
      {"crossword", "open settle=1800"}
    ])

    send_run("desk-fast", "macos", [{"home", "frames n=200 p95=6.2"}])

    {:ok, view, _html} = live(conn, ~p"/admin/vitals")
    html = view |> element("#vitals-devices") |> render()
    screens = view |> element("#vitals-screens") |> render()

    assert html =~ "phone-slow"
    assert html =~ "48.5 ms", html
    assert screens =~ "crossword"
    assert screens =~ "1800.0 ms", screens

    [slow_at, fast_at] =
      Enum.map(["phone-slow", "desk-fast"], fn device ->
        {at, _} = :binary.match(html, device)
        at
      end)

    assert slow_at < fast_at

    filtered =
      view
      |> form("#vitals-filters", %{platform: "macos", days: "7"})
      |> render_change()

    assert filtered =~ "desk-fast"
    refute filtered =~ "phone-slow"
  end

  test "devices and screens page apart, and a filter starts both again", %{conn: conn} do
    for n <- 1..51, do: send_run("phone-#{n}", "android", [{"home", "frames n=200 p95=#{n}.5"}])

    {:ok, view, _html} = live(conn, ~p"/admin/vitals")
    assigns = fn -> :sys.get_state(view.pid).socket.assigns end
    assert {length(assigns.().devices), assigns.().devices_count} == {50, 51}
    assert {length(assigns.().screens), assigns.().screens_count} == {1, 1}

    view |> element("button[phx-click='devices_next_page']") |> render_click()
    assert [%{device_id: "phone-1"}] = assigns.().devices
    assert length(assigns.().screens) == 1

    view |> form("#vitals-filters", %{platform: "android", days: "7"}) |> render_change()
    assert assigns.().devices_page == 1
  end
end
