defmodule GamendWeb.AdminLive.Vitals do
  @moduledoc """
  `/admin/vitals`: devices and screens set side by side by what their frames
  cost, from the `vitals` lines clients send through their logs
  (`Gamend.ClientLogs.Vitals`). Devices rank by their frame-weighted 95th
  percentile, screens by how long they take to open; both filter by
  platform, version, build and window.
  """
  use GamendWeb, :live_view

  alias Gamend.ClientLogs
  alias Gamend.ClientLogs.Vitals
  alias GamendWeb.LiveHelpers

  use GamendWeb.UrlState, reload: :load, keys: [:devices_page, :screens_page]

  @windows [{"24h", 1}, {"7d", 7}, {"30d", 30}, {"All", 0}]
  @page_size 50

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-4">
        <.admin_header page="/admin/vitals" />

        <div :if={not @enabled} class="alert alert-info text-sm">
          <div>
            <span class="font-semibold">Client log collection is off.</span>
            Clients send their vitals as client logs (category <span class="font-mono">vitals</span>); enable them with <span class="font-mono">GAMEND_CLIENT_LOGS_ENABLED=true</span>.
          </div>
        </div>

        <.form
          for={%{}}
          id="vitals-filters"
          phx-change="filter"
          phx-no-unused-field
          class="flex flex-wrap items-center gap-2"
        >
          <select name="platform" class="select select-sm" aria-label="Platform">
            <option value="">All platforms</option>
            <option :for={p <- @options.platforms} value={p} selected={p == @filters.platform}>
              {p}
            </option>
          </select>
          <select name="app_version" class="select select-sm" aria-label="Version">
            <option value="">All versions</option>
            <option :for={v <- @options.app_versions} value={v} selected={v == @filters.app_version}>
              {v}
            </option>
          </select>
          <select name="build" class="select select-sm" aria-label="Build">
            <option value="">All builds</option>
            <option :for={b <- @options.builds} value={b} selected={b == @filters.build}>
              {b}
            </option>
          </select>
          <select name="days" class="select select-sm" aria-label="Window">
            <option :for={{label, days} <- @windows} value={days} selected={days == @filters.days}>
              {label}
            </option>
          </select>
        </.form>

        <div class="card bg-base-200 p-4 space-y-2">
          <div class="font-semibold">Devices, slowest frames first</div>
          <p class="text-xs text-muted">
            Percentiles are each stretch's, weighted by its frames. Over 16.7 and over 33 ms are the share of frames past one and two frames at 60 Hz.
          </p>
          <div class="overflow-x-auto">
            <table class="table table-sm" id="vitals-devices">
              <thead>
                <tr>
                  <th>Device</th>
                  <th>Platform</th>
                  <th>Version</th>
                  <th class="text-right">p50</th>
                  <th class="text-right">p95</th>
                  <th class="text-right">p99</th>
                  <th class="text-right">&gt;16.7 ms</th>
                  <th class="text-right">&gt;33 ms</th>
                  <th class="text-right">Longest</th>
                  <th class="text-right">Frames</th>
                  <th class="text-right">Runs</th>
                </tr>
              </thead>
              <tbody>
                <tr :if={@devices == []}>
                  <td colspan="11" class="text-center text-muted">No frames yet</td>
                </tr>
                <tr :for={d <- @devices}>
                  <td class="font-mono text-xs">{blank(d.device_id)}</td>
                  <td>{blank(d.platform)}</td>
                  <td>{blank(d.app_version)} <span class="text-muted">{d.build}</span></td>
                  <td class="text-right tabular-nums">{ms(d.p50)}</td>
                  <td class="text-right tabular-nums font-semibold">{ms(d.p95)}</td>
                  <td class="text-right tabular-nums">{ms(d.p99)}</td>
                  <td class="text-right tabular-nums">{share(d.over16)}</td>
                  <td class="text-right tabular-nums">{share(d.over33)}</td>
                  <td class="text-right tabular-nums">{ms(d.max)}</td>
                  <td class="text-right tabular-nums">{d.frames}</td>
                  <td class="text-right tabular-nums">{d.runs}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <.pagination
            page={@devices_page}
            total_pages={@devices_total_pages}
            total_count={@devices_count}
            on_prev="devices_prev_page"
            on_next="devices_next_page"
            class="mt-4"
          />
        </div>

        <div class="card bg-base-200 p-4 space-y-2">
          <div class="font-semibold">Screens, slowest to open first</div>
          <div class="overflow-x-auto">
            <table class="table table-sm" id="vitals-screens">
              <thead>
                <tr>
                  <th>Screen</th>
                  <th class="text-right">Opens</th>
                  <th class="text-right">Mean open</th>
                  <th class="text-right">Longest open</th>
                  <th class="text-right">Frame p95</th>
                  <th class="text-right">&gt;16.7 ms</th>
                  <th class="text-right">Devices</th>
                </tr>
              </thead>
              <tbody>
                <tr :if={@screens == []}>
                  <td colspan="7" class="text-center text-muted">No screens yet</td>
                </tr>
                <tr :for={s <- @screens}>
                  <td class="font-mono text-xs">{blank(s.screen)}</td>
                  <td class="text-right tabular-nums">{s.opens}</td>
                  <td class="text-right tabular-nums font-semibold">{ms(s.open_ms)}</td>
                  <td class="text-right tabular-nums">{ms(s.open_max)}</td>
                  <td class="text-right tabular-nums">{ms(s.p95)}</td>
                  <td class="text-right tabular-nums">{share(s.over16)}</td>
                  <td class="text-right tabular-nums">{s.devices}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <.pagination
            page={@screens_page}
            total_pages={@screens_total_pages}
            total_count={@screens_count}
            on_prev="screens_prev_page"
            on_next="screens_next_page"
            class="mt-4"
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     socket
     |> assign(
       windows: @windows,
       enabled: ClientLogs.enabled?(),
       filters: %{platform: "", app_version: "", build: "", days: 7},
       devices_page: 1,
       screens_page: 1
     )
     |> GamendWeb.UrlState.from_url(params)
     |> load()}
  end

  event("filter", platform: :string, app_version: :string, build: :string, days: :string)
  @impl true
  def handle_event("filter", params, socket) do
    filters = %{
      platform: params["platform"] || "",
      app_version: params["app_version"] || "",
      build: params["build"] || "",
      days: window(params["days"])
    }

    {:noreply, socket |> assign(filters: filters, devices_page: 1, screens_page: 1) |> load()}
  end

  event("devices_prev_page")

  def handle_event("devices_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:devices_page) |> load()}

  event("devices_next_page")

  def handle_event("devices_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:devices_page) |> load()}

  event("screens_prev_page")

  def handle_event("screens_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:screens_page) |> load()}

  event("screens_next_page")

  def handle_event("screens_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:screens_page) |> load()}

  defp window(days) do
    case Integer.parse(to_string(days)) do
      {n, ""} when n in [0, 1, 7, 30] -> n
      _ -> 7
    end
  end

  defp load(socket) do
    %{filters: filters} = socket.assigns

    since =
      if filters.days > 0, do: DateTime.add(DateTime.utc_now(), -filters.days, :day)

    opts = [
      platform: filters.platform,
      app_version: filters.app_version,
      build: filters.build,
      since: since
    ]

    devices_count = Vitals.count_devices(opts)
    devices_pages = LiveHelpers.total_pages(devices_count, @page_size)
    devices_page = LiveHelpers.clamp_page(socket.assigns.devices_page, devices_pages)

    screens_count = Vitals.count_screens(opts)
    screens_pages = LiveHelpers.total_pages(screens_count, @page_size)
    screens_page = LiveHelpers.clamp_page(socket.assigns.screens_page, screens_pages)

    assign(socket,
      options: Vitals.options(),
      devices: Vitals.devices(opts ++ [page: devices_page, page_size: @page_size]),
      devices_count: devices_count,
      devices_total_pages: devices_pages,
      devices_page: devices_page,
      screens: Vitals.screens(opts ++ [page: screens_page, page_size: @page_size]),
      screens_count: screens_count,
      screens_total_pages: screens_pages,
      screens_page: screens_page
    )
  end

  defp blank(""), do: "—"
  defp blank(nil), do: "—"
  defp blank(value), do: value

  defp ms(nil), do: "—"
  defp ms(value), do: :erlang.float_to_binary(value / 1, decimals: 1) <> " ms"

  defp share(nil), do: "—"
  defp share(value), do: :erlang.float_to_binary(value / 1, decimals: 1) <> "%"
end
