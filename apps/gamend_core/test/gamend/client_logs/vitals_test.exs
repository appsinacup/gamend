defmodule Gamend.ClientLogs.VitalsTest do
  use Gamend.DataCase, async: false

  import ExUnit.CaptureLog

  alias Gamend.ClientLogs
  alias Gamend.ClientLogs.Vitals
  alias Gamend.Repo
  alias Gamend.SettingsHelpers

  setup do
    SettingsHelpers.put(:gamend_core, ClientLogs, :enabled, true)
    on_exit(fn -> SettingsHelpers.delete(:gamend_core, ClientLogs, :enabled) end)
    :ok
  end

  defp session_id, do: "vitals-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

  defp line(screen, message, category \\ "vitals"),
    do: %{"level" => "info", "category" => category, "screen" => screen, "message" => message}

  defp send_run(sid, device, entries, session \\ %{}) do
    payload = %{
      "session" =>
        Map.merge(
          %{
            "client_session_id" => sid,
            "device_id" => device,
            "platform" => "android",
            "app_version" => "2.0.0",
            "build" => "release"
          },
          session
        ),
      "entries" => entries
    }

    {{:ok, _}, _log} = with_log(fn -> ClientLogs.ingest(payload) end)
    :ok
  end

  test "parse/1 reads a frames and an open line, and nothing else" do
    assert {:frames, frames} =
             Vitals.parse(
               "frames n=100 fps=59.9 p50=4.0 p95=10.0 p99=20.0 max=31.5 over16=2.0 over33=0.5 over50=0 window=1280x720"
             )

    assert frames.frames == 100
    assert frames.p95_sum == 1000.0
    assert frames.over16_sum == 200.0
    assert frames.max_ms == 31.5

    assert {:open, %{open_ms: 250.0}} =
             Vitals.parse("open first=40.0 work=120.0 settle=250.0 frames=9")

    assert Vitals.parse("boot to=home ms=900") == nil
    assert Vitals.parse("frames n=0 p95=3") == nil
    assert Vitals.parse("hello") == nil
  end

  test "a run's lines sum per screen, weighted by frames, and batches add up" do
    sid = session_id()

    :ok =
      send_run(sid, "dev-a", [
        line("home", "frames n=100 p50=4 p95=10.5 p99=20 max=30 over16=2 over33=0"),
        line("home", "frames n=300 p50=4 p95=20 p99=40 max=50 over16=10 over33=1"),
        line("home", "open settle=200"),
        line("home", "a game line", "game")
      ])

    :ok =
      send_run(sid, "dev-a", [line("home", "open settle=400"), line("map", "open settle=900")])

    home = Repo.get_by!(Vitals, client_session_id: sid, screen: "home")
    assert home.frames == 400
    assert home.p95_sum == 100 * 10.5 + 300 * 20
    assert home.max_ms == 50.0
    assert home.opens == 2
    assert home.open_ms_sum == 600.0
    assert home.open_ms_max == 400.0
    assert home.platform == "android" and home.device_id == "dev-a"

    assert Repo.get_by!(Vitals, client_session_id: sid, screen: "map").opens == 1
  end

  test "devices rank by frame-weighted p95, screens by their opening, filtered" do
    :ok = send_run(session_id(), "fast", [line("home", "frames n=100 p95=8 over16=0")])

    :ok =
      send_run(session_id(), "slow", [
        line("home", "frames n=100 p95=40.25 over16=30 over33=10"),
        line("home", "open settle=100"),
        line("map", "open settle=1500")
      ])

    :ok =
      send_run(session_id(), "ios-one", [line("home", "frames n=10 p95=99")], %{
        "platform" => "ios"
      })

    assert [%{device_id: "ios-one"}, %{device_id: "slow"} = slow, %{device_id: "fast"}] =
             Vitals.devices()

    assert_in_delta slow.p95, 40.25, 0.001
    assert_in_delta slow.over16, 30.0, 0.001

    assert ["slow", "fast"] =
             Enum.map(Vitals.devices(platform: "android"), & &1.device_id)

    assert Vitals.count_devices() == 3
    assert Vitals.count_devices(platform: "android") == 2
    assert [%{device_id: "fast"}] = Vitals.devices(page: 3, page_size: 1)
    assert Vitals.count_screens() == length(Vitals.screens())
    assert [%{screen: "home"}] = Vitals.screens(page: 2, page_size: 1)

    assert [%{screen: "map", opens: 1} = map, %{screen: "home"} | _] = Vitals.screens()
    assert_in_delta map.open_ms, 1500.0, 0.001

    assert %{platforms: platforms} = Vitals.options()
    assert Enum.sort(platforms) == ["android", "ios"]
  end
end
