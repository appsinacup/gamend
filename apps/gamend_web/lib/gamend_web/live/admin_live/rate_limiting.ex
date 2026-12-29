defmodule GamendWeb.AdminLive.RateLimiting do
  use GamendWeb, :live_view

  alias Gamend.Bans
  alias GamendWeb.LiveHelpers

  require GamendWeb.Plugs.RateLimitBucket, as: RateLimitBucket

  @ice "ice"

  @refresh_interval 5_000

  use GamendWeb.UrlState, reload: :load_stats, keys: [:page, :page_size]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/rate_limiting">
          <:subtitle>
            Monitor rate limiting across HTTP, Auth, WebSocket, and WebRTC.
          </:subtitle>
          <:actions>
            <.link navigate={~p"/admin/bans?kind=ip"} class="btn btn-surface btn-sm">IP bans</.link>
          </:actions>
        </.admin_header>

        <%!-- Summary cards. There is no "Hammer banned" count: Hammer only
              counts, and bans live in IpBan's own table — the first card. --%>
        <div class="grid grid-cols-2 md:grid-cols-3 gap-4">
          <div class="card bg-base-200 p-4">
            <div class="text-xs text-muted">Active IP Bans</div>
            <div id="rate-limiting-ip-bans" class="text-2xl font-bold">{@ip_ban_count}</div>
          </div>
          <div class="card bg-base-200 p-4">
            <div class="text-xs text-muted">Rate Limited (now)</div>
            <div class={[
              "text-2xl font-bold",
              @rate_stats.limited > 0 && "text-warning"
            ]}>
              {@rate_stats.limited}
            </div>
          </div>
          <div class="card bg-base-200 p-4">
            <div class="text-xs text-muted">IPs Tracked</div>
            <div class="text-2xl font-bold">{@count}</div>
          </div>
        </div>

        <%!-- Per-bucket type breakdown --%>
        <div class="card bg-base-200 shadow">
          <div class="card-body">
            <h2 class="card-title text-lg">
              Traffic by Bucket Type <span class="text-xs font-normal text-muted">(live)</span>
            </h2>
            <div class="grid grid-cols-2 md:grid-cols-5 gap-3 mt-2">
              <%= for {type, label, badge_class} <- bucket_types() do %>
                <% bucket = Map.get(@rate_stats.by_type, type, %{count: 0, limited: 0, total_hits: 0}) %>
                <div class="bg-base-100 rounded-lg p-3">
                  <div class="flex items-center gap-2 mb-1">
                    <span class={["badge badge-xs font-bold", badge_class]}>{label}</span>
                  </div>
                  <div class="text-lg font-bold">
                    {bucket.count}
                    <span class="text-xs font-normal text-muted">
                      {if user_bucket?(type), do: "accounts", else: "addresses"}
                    </span>
                  </div>
                  <div class="text-xs text-muted">
                    {bucket.total_hits} requests counted
                  </div>
                  <%= if bucket.limited > 0 do %>
                    <div class="text-xs text-warning font-semibold">
                      {bucket.limited} rate limited
                    </div>
                  <% end %>
                </div>
              <% end %>
            </div>
          </div>
        </div>

        <%!-- Configuration --%>
        <div class="card bg-base-200 shadow">
          <div class="card-body">
            <h2 class="card-title text-lg">Configuration</h2>
            <p class="text-xs text-muted mb-3">
              Rate limit settings (set via GAMEND_RATELIMIT_* env vars — restart required to change).
            </p>
            <div class="overflow-x-auto">
              <table class="table table-sm">
                <thead>
                  <tr>
                    <th>Bucket</th>
                    <th class="text-right">Limit</th>
                    <th class="text-right">Window</th>
                  </tr>
                </thead>
                <tbody>
                  <tr>
                    <td>General (HTTP)</td>
                    <td class="text-right font-mono">{@config.general_limit}</td>
                    <td class="text-right font-mono">{div(@config.general_window, 1000)}s</td>
                  </tr>
                  <tr>
                    <td>Auth (login/register/OAuth)</td>
                    <td class="text-right font-mono">{@config.auth_limit}</td>
                    <td class="text-right font-mono">{div(@config.auth_window, 1000)}s</td>
                  </tr>
                  <tr id="rate-limiting-auto-ban">
                    <td>
                      Auto-ban (429s per address)
                      <span class="text-xs text-muted">
                        <%= if @config.auto_ban_denials > 0 do %>
                          banned for <.duration seconds={div(@config.auto_ban_duration, 1000)} />
                        <% else %>
                          off
                        <% end %>
                      </span>
                    </td>
                    <td class="text-right font-mono">{@config.auto_ban_denials}</td>
                    <td class="text-right font-mono">{div(@config.auto_ban_window, 1000)}s</td>
                  </tr>
                  <tr>
                    <td>WebSocket (per-user)</td>
                    <td class="text-right font-mono">{@config.ws_limit}</td>
                    <td class="text-right font-mono">{div(@config.ws_window, 1000)}s</td>
                  </tr>
                  <tr>
                    <td>WebRTC DataChannel (per-user)</td>
                    <td class="text-right font-mono">{@config.dc_limit}</td>
                    <td class="text-right font-mono">{div(@config.dc_window, 1000)}s</td>
                  </tr>
                  <tr>
                    <td>ICE Candidates (per-user)</td>
                    <td class="text-right font-mono">{@config.ice_limit}</td>
                    <td class="text-right font-mono">{div(@config.ice_window, 1000)}s</td>
                  </tr>
                  <tr>
                    <td>Signaling messages (per-user)</td>
                    <td class="text-right font-mono">{@config.signaling_ws_limit}</td>
                    <td class="text-right font-mono">
                      {div(@config.signaling_ws_window, 1000)}s
                    </td>
                  </tr>
                  <tr>
                    <td>Signaling ICE candidates (per-user)</td>
                    <td class="text-right font-mono">{@config.signaling_ice_limit}</td>
                    <td class="text-right font-mono">
                      {div(@config.signaling_ice_window, 1000)}s
                    </td>
                  </tr>
                  <tr>
                    <td>Max DataChannels per peer</td>
                    <td class="text-right font-mono">{@config.max_channels}</td>
                    <td class="text-right font-mono">—</td>
                  </tr>
                  <tr>
                    <td>Max DC message size</td>
                    <td class="text-right font-mono">{format_bytes(@config.max_message_size)}</td>
                    <td class="text-right font-mono">—</td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>
        </div>

        <%!-- Rate Limit Load (all IPs) --%>
        <div class="card bg-base-200 shadow">
          <div class="card-body">
            <h2 class="card-title text-lg">
              Rate Limit Load — All Tracked IPs
              <span class="text-xs font-normal text-muted">
                ({ngettext("%{count} entry", "%{count} entries", @count)}, auto-refreshes every 5s)
              </span>
            </h2>
            <p class="text-xs text-muted">
              Every address or account with requests counted in the current window, most first.
            </p>
            <p :if={not @ets_backend?} class="text-xs text-warning">
              The redis backend keeps its counters in Redis, which this page cannot read, so
              no live rows show here. Rate-limit denials are still counted on the admin dashboard.
            </p>

            <div class="overflow-x-auto mt-2">
              <table id="rate-limiting-usage" class="table table-sm">
                <thead>
                  <tr>
                    <th>Who</th>
                    <th class="text-right">Usage</th>
                    <th class="text-right">Limit</th>
                    <th class="text-right">Status</th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={{type, ip, count, limit} <- @usage}
                    id={"usage-#{type}-#{ip}"}
                  >
                    <td class="font-mono text-xs">
                      <span class={[
                        "badge badge-sm font-bold text-xs mr-2",
                        type_badge_class(type)
                      ]}>
                        {type_label(type)}
                      </span>
                      {who(type, ip)}
                    </td>
                    <td class="text-right">
                      <div class="flex items-center justify-end gap-2">
                        <div class="w-16 bg-base-300 rounded-full h-1.5">
                          <div
                            class={[
                              "h-1.5 rounded-full",
                              count >= limit && "bg-error",
                              count >= limit * 0.8 && count < limit && "bg-warning",
                              count < limit * 0.8 && "bg-success"
                            ]}
                            style={"width: #{min(count / max(limit, 1) * 100, 100)}%"}
                          >
                          </div>
                        </div>
                        <span class="font-mono text-xs">{count}</span>
                      </div>
                    </td>
                    <td class="text-right font-mono text-xs">{limit}</td>
                    <td class="text-right">
                      <span :if={count >= limit} class="badge badge-error badge-xs">
                        {if type == RateLimitBucket.auto_ban(), do: "Banned", else: "Blocked"}
                      </span>
                      <span
                        :if={count < limit && count >= limit * 0.8}
                        class="badge badge-warning badge-xs"
                      >
                        High
                      </span>
                      <span :if={count < limit * 0.8} class="badge badge-success badge-xs">
                        OK
                      </span>
                    </td>
                  </tr>
                  <tr :if={@usage == []}>
                    <td colspan="4" class="text-center text-xs text-muted py-4 italic">
                      No significant traffic in current window.
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <.pagination
              page={@page}
              total_pages={@total_pages}
              total_count={@count}
              page_size={@page_size}
              on_prev="prev_page"
              on_next="next_page"
              on_page_size="page_size"
              class="mt-4"
            />
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket), do: schedule_refresh()

    # The values the plug and channels enforce. These were `Keyword.get` reads
    # with their own fallbacks (1200/30/300/600), not the declared defaults.
    config = %{
      general_limit: rate_setting(:general_limit),
      general_window: rate_setting(:general_window_ms),
      auth_limit: rate_setting(:auth_limit),
      auth_window: rate_setting(:auth_window_ms),
      auto_ban_denials: rate_setting(:auto_ban_denials),
      auto_ban_window: rate_setting(:auto_ban_window_ms),
      auto_ban_duration: rate_setting(:auto_ban_duration_ms),
      ws_limit: rate_setting(:ws_limit),
      ws_window: rate_setting(:ws_window_ms),
      dc_limit: rate_setting(:dc_limit),
      dc_window: rate_setting(:dc_window_ms),
      ice_limit: rate_setting(:ice_limit),
      ice_window: rate_setting(:ice_window_ms),
      signaling_ws_limit: rate_setting(:signaling_ws_limit),
      signaling_ws_window: rate_setting(:signaling_ws_window_ms),
      signaling_ice_limit: rate_setting(:signaling_ice_limit),
      signaling_ice_window: rate_setting(:signaling_ice_window_ms),
      max_channels: 1,
      max_message_size: 65_536
    }

    {:ok,
     socket
     |> assign(
       config: config,
       ets_backend?: GamendWeb.RateLimit.backend() == GamendWeb.RateLimit.ETS,
       page: 1,
       page_size: 25
     )
     |> GamendWeb.UrlState.from_url(params)
     |> load_stats()}
  end

  event("prev_page")
  @impl true
  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> load_stats()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> load_stats()}

  event("page_size", size: :string)

  def handle_event("page_size", %{"size" => size}, socket),
    do: {:noreply, socket |> LiveHelpers.put_page_size(size) |> load_stats()}

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()

    {:noreply, load_stats(socket)}
  end

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  # ── Private helpers ─────────────────────────────────────────────────────

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  # Every counter is read for the totals; only the page's rows are kept and drawn.
  defp load_stats(socket) do
    {usage, stats} = Map.pop!(build_rate_limit_stats(), :usage)
    shown = LiveHelpers.slice_page(usage, socket.assigns.page, socket.assigns.page_size)

    assign(socket,
      ip_ban_count: Bans.count(%{kind: :ip, active: true}),
      rate_stats: stats,
      usage: shown.rows,
      count: shown.count,
      page: shown.page,
      total_pages: shown.total_pages
    )
  end

  @empty_stats %{limited: 0, usage: [], by_type: %{}}

  # Only the ETS backend's counters can be read from here; with Redis the page
  # says so above the table.
  defp build_rate_limit_stats do
    if GamendWeb.RateLimit.backend() == GamendWeb.RateLimit.ETS,
      do: build_rate_limit_stats(GamendWeb.RateLimit.ETS),
      else: @empty_stats
  end

  # Hammer names its ETS table after the backend module. This read
  # `GamendWeb.RateLimit`, a table that does not exist: tab2list raised, the
  # rescue answered zeros, and every live number on the page stayed 0.
  defp build_rate_limit_stats(table) do
    limits = bucket_limits()

    :ets.tab2list(table)
    |> Enum.reduce(
      %{usage: []},
      fn
        {{key, _window}, count, _expiry}, acc when is_binary(key) ->
          case String.split(key, ":", parts: 2) do
            [type, ip] ->
              limit = Map.get(limits, type, limits["general"])
              %{acc | usage: [{type, ip, count, limit} | acc.usage]}

            _ ->
              acc
          end

        _, acc ->
          acc
      end
    )
    |> Map.update!(:usage, fn usage ->
      # Aggregate across Hammer time windows: group by {type, ip}
      aggregated =
        usage
        |> Enum.group_by(fn {type, ip, _count, _limit} -> {type, ip} end)
        |> Enum.map(fn {{type, ip}, entries} ->
          max_count = entries |> Enum.map(fn {_, _, c, _} -> c end) |> Enum.max()
          limit = entries |> List.first() |> elem(3)
          {type, ip, max_count, limit}
        end)
        # Ties by who, so a row keeps its page from one refresh to the next.
        |> Enum.sort_by(fn {type, ip, count, _limit} -> {-count, type, ip} end)

      aggregated
    end)
    |> then(fn stats ->
      # Build per-bucket-type breakdown from aggregated usage
      by_type =
        stats.usage
        |> Enum.group_by(fn {type, _ip, _count, _limit} -> type end)
        |> Enum.into(%{}, fn {type, entries} ->
          unique_count = length(entries)
          total_hits = entries |> Enum.map(fn {_, _, c, _} -> c end) |> Enum.sum()
          limited = entries |> Enum.count(fn {_, _, c, l} -> c >= l end)
          {type, %{count: unique_count, total_hits: total_hits, limited: limited}}
        end)

      # Counted after grouping, so an IP over the limit in several windows is
      # one, as in the table's Blocked rows and the bucket cards. An address
      # whose 429s reached the auto-ban is banned, not limited: the first card.
      limited =
        Enum.count(stats.usage, fn {type, _, c, l} ->
          c >= l and type != RateLimitBucket.auto_ban()
        end)

      stats |> Map.put(:by_type, by_type) |> Map.put(:limited, limited)
    end)
  rescue
    _ -> @empty_stats
  end

  defp rate_setting(key), do: Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, key)

  # The limit each bucket prefix is enforced at, read from where the enforcing
  # code reads it. `lv_*` are the LiveView login/register buckets
  # (`GamendWeb.LiveHelpers.check_rate_limit/2`), on the HTTP settings.
  defp bucket_limits do
    general = rate_setting(:general_limit)

    %{
      "general" => general,
      "auth" => rate_setting(:auth_limit),
      "lv_general" => general,
      "lv_auth" => rate_setting(:auth_limit),
      "client_logs" => rate_setting(:client_logs_limit),
      RateLimitBucket.auto_ban() => rate_setting(:auto_ban_denials),
      "ws" => rate_setting(:ws_limit),
      "dc" => rate_setting(:dc_limit),
      "ice" => rate_setting(:ice_limit),
      "signaling_ws" => rate_setting(:signaling_ws_limit),
      "signaling_ice" => rate_setting(:signaling_ice_limit),
      "chatd" => positive_limit(:max_chat_messages_per_day, general),
      "chatrep" => positive_limit(:max_chat_reports_per_user_per_day, general)
    }
  end

  defp positive_limit(key, fallback) do
    case Gamend.Limits.get(key) do
      n when is_integer(n) and n > 0 -> n
      _ -> fallback
    end
  end

  # What a bucket's key is: an account, this server's own health check on
  # loopback, or an address (an IPv6 one by its /64).
  defp who(type, key) do
    cond do
      user_bucket?(type) -> "Account #{key}"
      key in ["::/64", "127.0.0.1", "::1"] -> "#{key} (this server's health check)"
      true -> key
    end
  end

  # Buckets keyed by user id rather than IP.
  defp user_bucket?(type),
    do: type in ["ws", "dc", @ice, "signaling_ws", "signaling_ice", "chatd", "chatrep"]

  defp bucket_types do
    [
      {RateLimitBucket.general(), "HTTP", "badge-primary"},
      {RateLimitBucket.auth(), "Auth", "badge-warning"},
      {"ws", "WebSocket", "badge-secondary"},
      {"dc", "WebRTC", "badge-info"},
      {@ice, "ICE", "badge-accent"}
    ]
  end

  defp type_badge_class(RateLimitBucket.auth()), do: "badge-warning"
  defp type_badge_class("dc"), do: "badge-info"
  defp type_badge_class("ws"), do: "badge-secondary"
  defp type_badge_class(@ice), do: "badge-accent"
  defp type_badge_class("lv_auth"), do: "badge-warning"
  defp type_badge_class("lv_general"), do: "badge-primary"
  defp type_badge_class(RateLimitBucket.auto_ban()), do: "badge-error"
  defp type_badge_class(_), do: "badge-primary"

  defp type_label("dc"), do: "WebRTC"
  defp type_label("ws"), do: "WebSocket"
  defp type_label(RateLimitBucket.auth()), do: "Auth"
  defp type_label(@ice), do: "ICE"
  defp type_label("lv_auth"), do: "LV Auth"
  defp type_label("lv_general"), do: "LV General"
  defp type_label(RateLimitBucket.client_logs()), do: "Client logs"
  defp type_label(RateLimitBucket.auto_ban()), do: "429s toward a ban"
  defp type_label("signaling_ws"), do: "Signaling"
  defp type_label("signaling_ice"), do: "Signaling ICE"
  defp type_label("chatd"), do: "Chat/day"
  defp type_label("chatrep"), do: "Reports/day"
  defp type_label(_), do: "HTTP"

  defp format_bytes(bytes) when bytes >= 1_048_576, do: "#{Float.round(bytes / 1_048_576, 1)} MB"
  defp format_bytes(bytes) when bytes >= 1024, do: "#{Float.round(bytes / 1024, 1)} KB"
  defp format_bytes(bytes), do: "#{bytes} B"
end
