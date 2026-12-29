defmodule GamendWeb.AdminLive.Connections do
  use GamendWeb, :live_view

  alias Gamend.Accounts
  alias GamendWeb.ConnectionTracker
  alias GamendWeb.LiveHelpers

  require Gamend.Placeholder, as: Placeholder
  require GamendWeb.ChannelTopic, as: ChannelTopic
  require GamendWeb.FilterValue, as: FilterValue
  require GamendWeb.UrlParam, as: UrlParam

  @unknown Placeholder.unknown()
  @websocket "websocket"

  @refresh_interval 3_000

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/connections" />

        <%!-- Summary cards --%>
        <div class="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-6 gap-4">
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">Total Connections</div>
            <div class="text-2xl font-bold">{@conn_stats.total_connections}</div>
          </div>
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">WebSockets</div>
            <div class="text-2xl font-bold">{@conn_stats.ws_sockets}</div>
          </div>
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">LiveViews</div>
            <div class="text-2xl font-bold">{@conn_stats.live_views}</div>
          </div>
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">Anonymous</div>
            <div class="text-2xl font-bold">{@anonymous_live_views}</div>
            <div class="text-xs text-muted truncate">LiveViews, no account</div>
          </div>
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">WebRTC</div>
            <div class="text-2xl font-bold">{@conn_stats.webrtc_peers}</div>
          </div>
          <div class="bg-base-100 rounded-lg shadow-sm p-4">
            <div class="text-xs text-muted">Cluster Nodes</div>
            <div class="text-2xl font-bold">{@cluster_size}</div>
            <div class="text-xs text-muted truncate">{node()}</div>
          </div>
        </div>

        <%!-- How it works callout --%>
        <div class="alert shadow-sm">
          <.icon name="hero-information-circle-solid" class="w-5 h-5" />
          <div>
            <p class="text-sm">
              <strong>1 WebSocket = multiple channels.</strong>
              Each game client opens a single WebSocket connection (via UserSocket), then joins multiple
              channel topics (user, lobby, groups, etc.) over that same connection. LiveView pages also
              use WebSocket (separate, Phoenix-managed). WebRTC peers run alongside both and provide
              low-latency DataChannels for high-frequency game data.
            </p>
          </div>
        </div>

        <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
          <%!-- WebSocket Channels breakdown --%>
          <div class="card bg-base-200 shadow">
            <div class="card-body">
              <h2 class="card-title text-lg flex items-center gap-2">
                WebSocket Channels
                <span class="badge badge-sm badge-primary">{@conn_stats.total_channels}</span>
              </h2>
              <p class="text-xs text-muted mb-2">
                {ngettext(
                  "Channel processes running on %{count} WebSocket connection.",
                  "Channel processes running on %{count} WebSocket connections.",
                  @conn_stats.ws_sockets
                )}
              </p>
              <div class="overflow-x-auto">
                <table class="table table-sm">
                  <thead>
                    <tr>
                      <th>Channel Type</th>
                      <th class="text-right">Count</th>
                      <th class="text-right">Description</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr>
                      <td class="font-medium">User</td>
                      <td class="text-right font-mono">{@conn_stats.user_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Authenticated users (notifications, presence)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Lobby</td>
                      <td class="text-right font-mono">{@conn_stats.lobby_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-lobby events (members + spectators)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Lobbies</td>
                      <td class="text-right font-mono">{@conn_stats.lobbies_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Global lobby list feed
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Group</td>
                      <td class="text-right font-mono">{@conn_stats.group_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-group events (members)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Groups</td>
                      <td class="text-right font-mono">{@conn_stats.groups_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Global group list feed
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Party</td>
                      <td class="text-right font-mono">{@conn_stats.party_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-party events (members)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Tournament</td>
                      <td class="text-right font-mono">{@conn_stats.tournament_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-tournament events (watchers)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Leaderboard</td>
                      <td class="text-right font-mono">{@conn_stats.leaderboard_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-leaderboard events (watchers)
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Quests</td>
                      <td class="text-right font-mono">{@conn_stats.quests_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Quest catalogue feed
                      </td>
                    </tr>
                    <tr>
                      <td class="font-medium">Signaling</td>
                      <td class="text-right font-mono">{@conn_stats.signaling_channels}</td>
                      <td class="text-right text-xs text-muted">
                        Per-lobby WebRTC setup (offers, answers, ICE)
                      </td>
                    </tr>
                    <tr class="font-bold border-t border-base-300">
                      <td>Total</td>
                      <td class="text-right font-mono">{@conn_stats.total_channels}</td>
                      <td></td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>
          </div>

          <%!-- LiveView + WebRTC --%>
          <div class="space-y-6">
            <%!-- LiveView Sessions --%>
            <div class="card bg-base-200 shadow">
              <div class="card-body">
                <h2 class="card-title text-lg flex items-center gap-2">
                  LiveView Sessions
                  <span class="badge badge-sm badge-primary">{@conn_stats.live_views}</span>
                </h2>
                <p class="text-xs text-muted mb-2">
                  Active browser tabs with server-rendered real-time pages
                </p>
                <%= if @live_view_pages == [] do %>
                  <div class="text-center py-4 text-muted text-sm">
                    No LiveView sessions active
                  </div>
                <% else %>
                  <div class="overflow-x-auto">
                    <table class="table table-sm">
                      <thead>
                        <tr>
                          <th>Page</th>
                          <th class="text-right">Active</th>
                        </tr>
                      </thead>
                      <tbody>
                        <tr :for={{module, count} <- @live_view_pages}>
                          <td class="font-mono text-xs">{short_module(module)}</td>
                          <td class="text-right font-mono">{count}</td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                <% end %>
              </div>
            </div>
            <%!-- WebRTC Peers --%>
            <div class="card bg-base-200 shadow">
              <div class="card-body">
                <h2 class="card-title text-lg flex items-center gap-2">
                  WebRTC <span class="badge badge-sm badge-primary">{@conn_stats.webrtc_peers}</span>
                </h2>
                <p class="text-xs text-muted mb-2">
                  Active DataChannel connections
                </p>
                <%= if @webrtc_users == [] do %>
                  <div class="text-center py-4 text-muted text-sm">
                    No WebRTC peers active
                  </div>
                <% else %>
                  <div class="overflow-x-auto">
                    <table class="table table-sm">
                      <thead>
                        <tr>
                          <th>User</th>
                          <th>PID</th>
                        </tr>
                      </thead>
                      <tbody id="connections-webrtc">
                        <tr :for={peer <- @webrtc_users}>
                          <td class="text-sm" title={peer.user_id}>
                            <div class="flex items-center gap-2">
                              <.user_avatar user={@user_names[peer.user_id]} class="size-6 shrink-0" />
                              {user_display(@user_names[peer.user_id])}
                            </div>
                          </td>
                          <td class="font-mono text-xs text-muted">{peer.pid}</td>
                        </tr>
                      </tbody>
                    </table>
                  </div>

                  <.pagination
                    page={@webrtc_page}
                    total_pages={@webrtc_total_pages}
                    total_count={@webrtc_count}
                    on_prev="webrtc_prev_page"
                    on_next="webrtc_next_page"
                    class="mt-4"
                  />
                <% end %>
              </div>
            </div>
          </div>
        </div>

        <%!-- Connected Users --%>
        <div class="card bg-base-200 shadow">
          <div class="card-body">
            <h2 class="card-title text-lg flex items-center gap-2">
              Connected Users
              <span class="badge badge-sm badge-primary">{@total_connected_users}</span>
            </h2>
            <p class="text-sm text-muted mb-4">
              All users with active connections (WebSocket channels, LiveView, or WebRTC).
              The rest are anonymous: {@anonymous_live_views} LiveViews with no account (visitors, or crawlers that run JavaScript).
            </p>

            <%!-- Filter buttons --%>
            <div class="flex flex-wrap gap-2 mb-4">
              <button
                :for={
                  {label, value} <- [
                    {"All", "all"},
                    {"WebSocket", "websocket"},
                    {"LiveView", "liveview"},
                    {"WebRTC", "webrtc"}
                  ]
                }
                phx-click="filter-connections"
                phx-value-filter={value}
                class={[
                  "btn btn-sm",
                  if(@conn_filter == value, do: "btn-primary", else: "btn-surface")
                ]}
              >
                {label}
              </button>
            </div>

            <%= if @paged_users == [] do %>
              <div class="text-center py-8 text-muted">
                No users currently connected
              </div>
            <% else %>
              <div class="overflow-x-auto">
                <table class="table table-sm table-zebra">
                  <thead>
                    <tr>
                      <th>User</th>
                      <th>Wire</th>
                      <th>Connection Types</th>
                      <th>Details</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={user <- @paged_users} id={"conn-user-#{user.user_id}"}>
                      <td class="text-sm" title={user.user_id}>
                        <div class="flex items-center gap-2">
                          <.user_avatar user={@user_names[user.user_id]} class="size-6 shrink-0" />
                          {user_display(@user_names[user.user_id])}
                        </div>
                      </td>
                      <td>
                        <span
                          :if={user.format}
                          class={[
                            "badge badge-sm",
                            if(user.format == "protobuf", do: "badge-success", else: "badge-ghost")
                          ]}
                          title={
                            if(user.format == "protobuf",
                              do: "Events are pushed as binary protobuf frames",
                              else:
                                "Events are pushed as JSON — either not requested, or requested and downgraded because the socket negotiated the v1 serializer"
                            )
                          }
                        >
                          {user.format}
                        </span>
                      </td>
                      <td>
                        <div class="flex flex-wrap gap-1">
                          <span
                            :if={user.channels != []}
                            class="badge badge-sm badge-primary"
                          >
                            WebSocket
                          </span>
                          <span :if={user.live_view} class="badge badge-sm badge-primary">
                            LiveView
                          </span>
                          <span :if={user.webrtc} class="badge badge-sm badge-primary">
                            WebRTC
                          </span>
                        </div>
                      </td>
                      <td class="text-xs text-muted">
                        <span class="font-mono">
                          {Enum.join(user.detail_labels, ", ")}
                        </span>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>

              <.pagination
                page={@conn_page}
                total_pages={@conn_total_pages}
                total_count={@conn_filtered_count}
                on_prev="conn_prev_page"
                on_next="conn_next_page"
                class="mt-4"
              />
            <% end %>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @per_page 25

  use GamendWeb.UrlState,
    reload: :assign_all,
    keys: [
      :webrtc_page,
      conn_page: [param: UrlParam.page()],
      conn_filter: [param: UrlParam.filter()]
    ]

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket), do: schedule_refresh()

    socket =
      socket
      |> assign(conn_page: 1, webrtc_page: 1, conn_filter: FilterValue.everything())
      |> GamendWeb.UrlState.from_url(params)
      |> assign_all()

    {:ok, socket}
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()
    {:noreply, assign_all(socket)}
  end

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  event("filter-connections", filter: :string)
  @impl true
  def handle_event("filter-connections", %{"filter" => filter}, socket) do
    {:noreply,
     socket
     |> assign(conn_filter: filter, conn_page: 1)
     |> assign_all()}
  end

  event("conn_prev_page")
  @impl true
  def handle_event("conn_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:conn_page) |> assign_all()}

  event("conn_next_page")
  @impl true
  # assign_all/1 clamps to the last page as well.
  def handle_event("conn_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:conn_page) |> assign_all()}

  event("webrtc_prev_page")

  def handle_event("webrtc_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:webrtc_page) |> assign_all()}

  event("webrtc_next_page")

  def handle_event("webrtc_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:webrtc_page) |> assign_all()}

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  defp assign_all(socket) do
    all = ConnectionTracker.all_registered()
    connected_users = build_connected_users(all)

    filter = socket.assigns.conn_filter

    filtered =
      case filter do
        @websocket -> Enum.filter(connected_users, &(&1.channels != []))
        "liveview" -> Enum.filter(connected_users, & &1.live_view)
        "webrtc" -> Enum.filter(connected_users, & &1.webrtc)
        _all -> connected_users
      end

    users = LiveHelpers.slice_page(filtered, socket.assigns.conn_page, @per_page)

    webrtc =
      all |> build_webrtc_users() |> LiveHelpers.slice_page(socket.assigns.webrtc_page, @per_page)

    assign(socket,
      conn_stats: ConnectionTracker.cluster_counts(),
      total_connected_users: length(connected_users),
      paged_users: users.rows,
      conn_filtered_count: users.count,
      conn_total_pages: users.total_pages,
      conn_page: users.page,
      live_view_pages: build_live_view_pages(all),
      anonymous_live_views: count_anonymous(all),
      webrtc_users: webrtc.rows,
      webrtc_count: webrtc.count,
      webrtc_total_pages: webrtc.total_pages,
      webrtc_page: webrtc.page,
      user_names: Accounts.users_by_ids(Enum.map(users.rows ++ webrtc.rows, & &1.user_id)),
      cluster_size: 1 + length(Node.list())
    )
  end

  defp build_connected_users(all) do
    channel_types = [
      {:user_channel, ChannelTopic.user()},
      {:lobby_channel, ChannelTopic.lobby()},
      {:group_channel, ChannelTopic.group()},
      {:party_channel, ChannelTopic.party()},
      {:tournament_channel, ChannelTopic.tournament()},
      {:leaderboard_channel, ChannelTopic.leaderboard()},
      {:signaling_channel, ChannelTopic.signaling()}
    ]

    user_data =
      Enum.reduce(channel_types, %{}, fn {type, label}, acc ->
        merge_channel_users(Map.get(all, type, []), label, acc)
      end)

    # Add LiveView info
    user_data =
      Enum.reduce(Map.get(all, :live_view, []), user_data, fn {_pid, meta}, acc ->
        user_id = Map.get(meta, :user_id)
        module = Map.get(meta, :module, @unknown)

        if user_id do
          Map.update(
            acc,
            user_id,
            %{channels: [], live_view: true, live_view_pages: [module], webrtc: false},
            fn existing ->
              %{existing | live_view: true, live_view_pages: [module | existing.live_view_pages]}
            end
          )
        else
          acc
        end
      end)

    # Wire format per user, from the socket registration. "is this client
    # actually on protobuf" cannot be answered from the channel list — the
    # server silently falls back to JSON on a v1 serializer, and everything
    # keeps working, so nothing else would show it.
    formats =
      all
      |> Map.get(:ws_socket, [])
      |> Enum.reduce(%{}, fn {_pid, meta}, acc ->
        case {Map.get(meta, :user_id), Map.get(meta, :format)} do
          {user_id, format} when is_binary(user_id) and is_binary(format) ->
            Map.put(acc, user_id, format)

          _ ->
            acc
        end
      end)

    # Add WebRTC info
    webrtc_users =
      all
      |> Map.get(:webrtc_peer, [])
      |> Enum.map(fn {_pid, meta} -> Map.get(meta, :user_id) end)
      |> MapSet.new()

    user_data
    |> Enum.map(fn {user_id, data} ->
      ws_labels = data.channels |> Enum.uniq() |> Enum.sort() |> Enum.map(&"WebSocket:#{&1}")
      lv_labels = data.live_view_pages |> Enum.uniq() |> Enum.map(&"LiveView:#{short_module(&1)}")

      %{
        user_id: user_id,
        channels: data.channels |> Enum.uniq() |> Enum.sort(),
        format: Map.get(formats, user_id),
        live_view: data.live_view,
        webrtc: MapSet.member?(webrtc_users, user_id),
        detail_labels: ws_labels ++ lv_labels
      }
    end)
    |> Enum.sort_by(& &1.user_id)
  end

  defp build_live_view_pages(all) do
    all
    |> Map.get(:live_view, [])
    |> Enum.map(fn {_pid, meta} -> Map.get(meta, :module, @unknown) end)
    |> Enum.frequencies()
    |> Enum.sort_by(fn {_, count} -> count end, :desc)
  end

  # LiveViews with no account: the user list cannot show them, so the page
  # counts them instead.
  defp count_anonymous(all) do
    all
    |> Map.get(:live_view, [])
    |> Enum.count(fn {_pid, meta} -> is_nil(Map.get(meta, :user_id)) end)
  end

  defp build_webrtc_users(all) do
    all
    |> Map.get(:webrtc_peer, [])
    |> Enum.map(fn {pid, meta} ->
      %{user_id: Map.get(meta, :user_id), pid: inspect(pid)}
    end)
    |> Enum.sort_by(&{&1.user_id, &1.pid})
  end

  defp short_module(module) do
    module
    |> String.replace("GamendWeb.", "")
    |> String.replace("AdminLive.", "Admin.")
  end

  defp merge_channel_users(entries, label, acc) do
    Enum.reduce(entries, acc, fn {_pid, meta}, inner_acc ->
      user_id = Map.get(meta, :user_id)

      if user_id do
        Map.update(
          inner_acc,
          user_id,
          %{channels: [label], live_view: false, live_view_pages: [], webrtc: false},
          fn existing -> %{existing | channels: [label | existing.channels]} end
        )
      else
        inner_acc
      end
    end)
  end
end
