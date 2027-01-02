defmodule GamendWeb.LeaderboardsLive do
  @moduledoc """
  Public-facing leaderboards view.

  Users can browse active and historical leaderboards and see their rank.
  Leaderboards are grouped by slug, showing the active/latest one by default
  with navigation to previous seasons.

  A board's page has a button to where it is climbed, beside its title,
  when the host says where (`Leaderboards.host_action/2`,
  `config :gamend_core, :leaderboard_action`).

  A board with several rankings may declare views in its metadata: a tab
  per key and filters that add a part to it (`GamendWeb.LeaderboardViews`),
  held in the URL (`?tab=match&lang=es_es`). Every read on the page (the
  rows, their count, the reader's own rank) is the view's one key.

  A board with an all-time ranking (`Leaderboards.all_time?/1`: a `:best`
  board with seasons) has two tabs above its season, the season's length
  ("Monthly") and All time (`?period=all`), which reads every season as
  one ranking, the view's tab and filters kept.

  A row of another player opens their window for a signed-in reader
  (`GamendWeb.PlayerWindow`: Add friend, Report, Block). A player the reader
  blocked is a row with no name and no picture, and a tap offers Unblock.
  """
  use GamendWeb, :live_view

  alias Gamend.Accounts.Scope
  alias Gamend.Friends
  alias Gamend.Leaderboards
  alias Gamend.Leaderboards.Leaderboard
  alias GamendWeb.ContentText
  alias GamendWeb.LeaderboardViews
  alias GamendWeb.LiveHelpers
  alias GamendWeb.OnMount.SeoTitle
  alias GamendWeb.PlayerWindow
  alias GamendWeb.Plugs.FeatureGate

  # A board's own page reads its records in `handle_params/3`.
  use GamendWeb.UrlState,
    reload: :reload_groups,
    keys: [:page, :page_size, :records_page, :records_search]

  require GamendWeb.FilterValue, as: FilterValue

  @impl true
  def mount(params, _session, socket) do
    unless FeatureGate.enabled?(:list_leaderboards) do
      raise GamendWeb.NotFoundError
    end

    socket =
      socket
      |> assign(:locale, Gettext.get_locale(GamendWeb.Gettext))
      |> assign(:page_title, gettext("Leaderboards"))
      |> assign(:page, 1)
      |> assign(:page_size, 25)
      |> assign(:selected_leaderboard, nil)
      |> assign(:slug_leaderboards, [])
      |> assign(:current_season_index, 0)
      |> assign(:records_page, 1)
      |> assign(:records_search, "")
      |> assign(:blocked, MapSet.new())
      |> assign(:user_record, nil)
      |> assign(:board_action, nil)
      |> assign(:view, nil)
      |> assign(:record_key, "")
      |> assign(:all_time, false)
      |> assign(:period_tabs, nil)
      |> GamendWeb.UrlState.from_url(params)
      |> reload_groups()

    {:ok, socket}
  end

  @impl true
  # A hidden board is shown by the host's own pages, never here.
  def handle_params(%{"slug" => slug, "id" => id} = params, _uri, socket) do
    case Leaderboards.get_leaderboard(id) do
      board when is_nil(board) or board.hidden ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Not found"))
         |> push_navigate(to: ~p"/leaderboards")}

      leaderboard ->
        # Verify slug matches, redirect if not
        cond do
          leaderboard.slug != slug ->
            # Wrong slug, redirect to correct one
            {:noreply, push_navigate(socket, to: leaderboard_path(leaderboard, params))}

          Leaderboards.Leaderboard.active?(leaderboard) ->
            # Active leaderboard should use slug-only URL
            {:noreply, push_navigate(socket, to: leaderboard_path(leaderboard, params))}

          true ->
            load_leaderboard(socket, leaderboard, params)
        end
    end
  end

  def handle_params(%{"slug" => slug} = params, _uri, socket) do
    # Slug-only URL: load the active leaderboard directly
    case Leaderboards.get_active_leaderboard_by_slug(slug) do
      board when is_nil(board) or board.hidden ->
        # No active one, redirect to the latest with ID (never a hidden one)
        case Leaderboards.list_leaderboards_by_slug(slug) do
          [latest | _] ->
            {:noreply, push_navigate(socket, to: leaderboard_path(latest, params))}

          [] ->
            {:noreply,
             socket
             |> put_flash(:error, gettext("Not found"))
             |> push_navigate(to: ~p"/leaderboards")}
        end

      leaderboard ->
        # Active leaderboard found, load it directly
        load_leaderboard(socket, leaderboard, params)
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply,
     socket
     |> SeoTitle.assign_page_title(gettext("Leaderboards"))
     |> assign(:selected_leaderboard, nil)
     |> assign(:slug_leaderboards, [])
     |> assign(:current_season_index, 0)
     |> assign(:user_record, nil)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <%!-- One title: a board's own (its icon and name), else the list's.
              Back: from a board to the list; the list has none. --%>
        <div data-heading-fit class="flex items-center gap-3">
          <.back_link
            :if={@selected_leaderboard}
            always
            navigate={
              GamendWeb.HostLayouts.localized_href(
                "/leaderboards",
                GamendWeb.HostLayouts.current_locale()
              )
            }
          />
          <.page_title :if={@selected_leaderboard} class="flex min-w-0 items-center gap-3">
            <%!-- The section's colour, as the list's own title wears it. --%>
            <span data-tone={GamendWeb.HostLayouts.nav_tone("/leaderboards")} class="contents">
              <.entity_icon
                icon_url={@selected_leaderboard.icon_url}
                type={:leaderboard}
                class="size-8 shrink-0 text-(--nav-tone) sm:size-9 fit-icon:hidden"
              />
            </span>
            <span class="min-w-0 break-words fit-cut:truncate">{@selected_leaderboard.title}</span>
          </.page_title>
          <.page_title
            :if={!@selected_leaderboard}
            icon={GamendWeb.HostLayouts.nav_icon("/leaderboards", "hero-chart-bar-solid")}
            tone={GamendWeb.HostLayouts.nav_tone("/leaderboards")}
          >
            {gettext("Leaderboards")}
            <span class="text-muted font-normal">({@count})</span>
          </.page_title>
          <.action_button
            :if={@selected_leaderboard && @board_action}
            action={@board_action}
            locale={@locale}
            class="ms-auto shrink-0"
          />
        </div>

        <%!-- The pages beside the list under the host's link, if any. --%>
        <GamendWeb.HostLayoutNavigation.page_tabs
          current_scope={@current_scope}
          current_path={assigns[:current_path]}
        />

        <%= if @selected_leaderboard do %>
          <.render_leaderboard_detail
            leaderboard={@selected_leaderboard}
            slug_leaderboards={@slug_leaderboards}
            current_season_index={@current_season_index}
            records={@records}
            records_page={@records_page}
            records_total_pages={@records_total_pages}
            records_count={@records_count}
            user_record={@user_record}
            records_search={@records_search}
            current_user_id={@current_scope && Scope.user(@current_scope) && @current_scope.user_id}
            locale={@locale}
            view={@view}
            all_time={@all_time}
            period_tabs={@period_tabs}
            blocked={@blocked}
          />
          <.live_component module={PlayerWindow} id={player_window()} current_scope={@current_scope} />
        <% else %>
          <.render_group_list
            groups={@groups}
            page={@page}
            page_size={@page_size}
            total_pages={@total_pages}
            count={@count}
            locale={@locale}
          />
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  # ---------------------------------------------------------------------------
  # Render Components
  # ---------------------------------------------------------------------------

  defp render_group_list(assigns) do
    ~H"""
    <div class="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
      <.entity_card
        :for={group <- @groups}
        navigate={~p"/leaderboards/#{group.slug}"}
        title={group.title}
        icon_url={group.icon_url}
        type={:leaderboard}
        tone={GamendWeb.HostLayouts.nav_tone("/leaderboards")}
        description={group.description}
      >
        <:badges>
          <%= if group.active_id do %>
            <span class="badge badge-success">{gettext("Active")}</span>
          <% else %>
            <span class="badge badge-neutral">{gettext("Ended")}</span>
          <% end %>
          <span :if={group.season_count > 1} class="badge badge-ghost badge-sm text-nowrap">
            {group.season_count}
          </span>
        </:badges>
      </.entity_card>
    </div>

    <%= if @groups == [] do %>
      <div class="text-center py-12 text-muted">
        <p>{gettext("No results.")}</p>
      </div>
    <% end %>

    <div class="mt-6 flex justify-center">
      <.pagination
        page={@page}
        total_pages={@total_pages}
        page_size={@page_size}
        on_prev="prev_page"
        on_next="next_page"
        on_page_size="leaderboards_page_size"
      />
    </div>
    """
  end

  defp render_leaderboard_detail(assigns) do
    ~H"""
    <%!-- The title row (Back, icon, name, the board's button) is the
          page's. Under it: the period (the season or all time), the season
          (Older and Newer around its number, its dates beside it), then
          what the board counts with its state on the right. All time has
          no season, dates or state. --%>
    <div class="mb-6 space-y-4">
      <div
        :if={
          @period_tabs || length(@slug_leaderboards) > 1 || @leaderboard.starts_at ||
            @leaderboard.ends_at
        }
        class="flex flex-wrap items-center gap-x-4 gap-y-2"
      >
        <div :if={@period_tabs} role="tablist" class="tabs tabs-box w-fit">
          <.link
            :for={tab <- @period_tabs}
            role="tab"
            patch={tab.path}
            aria-selected={to_string(tab.active)}
            class={["tab", tab.active && "tab-active"]}
          >
            {tab.label}
          </.link>
        </div>
        <div
          :if={!@all_time and length(@slug_leaderboards) > 1}
          class="flex items-center gap-1 rounded-lg bg-base-200 px-1 py-1"
        >
          <button
            phx-click="prev_season"
            class="btn btn-sm btn-ghost btn-square"
            disabled={@current_season_index >= length(@slug_leaderboards) - 1}
            title={gettext("Older")}
            aria-label={gettext("Older")}
          >
            <.icon name="hero-chevron-left-solid" class="size-4 rtl:-scale-x-100" />
          </button>
          <div class="px-1 text-sm">
            <span class="font-medium">
              {"##{length(@slug_leaderboards) - @current_season_index}"}
            </span>
            <span class="text-muted">
              {"/ #{length(@slug_leaderboards)}"}
            </span>
          </div>
          <button
            phx-click="next_season"
            class="btn btn-sm btn-ghost btn-square"
            disabled={@current_season_index <= 0}
            title={gettext("Newer")}
            aria-label={gettext("Newer")}
          >
            <.icon name="hero-chevron-right-solid" class="size-4 rtl:-scale-x-100" />
          </button>
        </div>
        <span
          :if={!@all_time and (@leaderboard.starts_at || @leaderboard.ends_at)}
          class="text-sm text-muted"
        >
          <%= cond do %>
            <% @leaderboard.starts_at && @leaderboard.ends_at -> %>
              <.timestamp at={@leaderboard.starts_at} format="date" /> —
              <.timestamp at={@leaderboard.ends_at} format="date" />
              <%!-- A running season: how long is left matters more than the last day. --%>
              <span :if={DateTime.after?(@leaderboard.ends_at, DateTime.utc_now())}>
                · {gettext("ends")} <.timestamp at={@leaderboard.ends_at} />
              </span>
            <% @leaderboard.ends_at -> %>
              <.timestamp at={@leaderboard.ends_at} format="date" />
            <% @leaderboard.starts_at -> %>
              <.timestamp at={@leaderboard.starts_at} format="date" />
            <% true -> %>
          <% end %>
        </span>
      </div>

      <div class="flex items-start justify-between gap-3">
        <p class="text-muted">{@leaderboard.description}</p>
        <%= cond do %>
          <% @all_time -> %>
          <% Leaderboard.active?(@leaderboard) -> %>
            <span class="badge badge-success shrink-0">{gettext("Active")}</span>
          <% true -> %>
            <span class="badge badge-neutral shrink-0">{gettext("Ended")}</span>
        <% end %>
      </div>
    </div>

    <.view_controls :if={@view} view={@view} leaderboard={@leaderboard} />

    <%= if @user_record do %>
      <div class="card bg-primary/10 border border-primary/30 mb-6">
        <div class="card-body py-4">
          <div class="flex items-center justify-between">
            <div>
              <span class="text-sm text-muted">
                {gettext("Rank")}
              </span>
              <div class="text-2xl font-bold">#{@user_record.rank}</div>
            </div>
            <div class="text-end">
              <span class="text-sm text-muted">
                {score_label(@leaderboard)}
              </span>
              <div class="text-2xl font-bold">
                {format_score(@user_record.score, @leaderboard)}
              </div>
            </div>
          </div>
          <%!-- A guest's record: kept, but the board lists registered
                players only (`Gamend.AccountRequired`). The rank is where
                it would stand. --%>
          <div
            :if={@user_record.hidden}
            class="mt-3 flex flex-wrap items-center justify-between gap-3 border-t border-primary/20 pt-3"
          >
            <p class="text-sm text-muted">
              {gettext("Only you see this rank. Register to appear on the board.")}
            </p>
            <.link href={register_href(@locale)} class="btn btn-primary btn-sm">
              <.icon name="hero-user-plus-solid" class="size-4" />
              {gettext("Register")}
            </.link>
          </div>
        </div>
      </div>
    <% end %>

    <div class="card bg-base-200">
      <div class="card-body">
        <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <h2 class="card-title">
            {gettext("Rankings")}
            <span class="text-muted font-normal text-base">({@records_count})</span>
          </h2>

          <form
            phx-change="search"
            phx-no-unused-field
            phx-submit="search"
            id="records-search-form"
            class="sm:w-64"
          >
            <.input
              name="search"
              value={@records_search}
              placeholder={gettext("Search...")}
              phx-debounce="300"
              type="text"
            />
          </form>
        </div>

        <div class="overflow-x-auto">
          <%!-- The name column takes every spare pixel, the other two their
                content: an auto table shares the spare width by each column's
                content, so a board with longer names drew narrower Rank and
                Score columns than its neighbour tab. --%>
          <table class="table">
            <thead>
              <tr>
                <th class="whitespace-nowrap">{gettext("Rank")}</th>
                <th class="w-full">{gettext("Name")}</th>
                <th class="text-end whitespace-nowrap">{score_label(@leaderboard)}</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={record <- @records}
                class={[
                  record.user_id != nil && record.user_id == @current_user_id && "bg-primary/10"
                ]}
              >
                <td><.leaderboard_rank rank={record.rank} /></td>
                <%!-- `max-w-0`: the name's cell takes what the rank and the score
                      leave, and a long name is cut there; with none, a phone's
                      table ran past its card and hid the score. --%>
                <td class="max-w-0">
                  <.row_player
                    record={record}
                    leaderboard={@leaderboard}
                    view={@view}
                    current_user_id={@current_user_id}
                    blocked={@blocked}
                  />
                </td>
                <td class="text-end font-mono whitespace-nowrap">
                  {format_score(record.score, @leaderboard)}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <%= if @records == [] do %>
          <div class="text-center py-8 text-muted">
            <p>{gettext("No results.")}</p>
          </div>
        <% end %>

        <%= if @records_total_pages > 1 do %>
          <div class="mt-4 flex justify-center">
            <.pagination
              page={@records_page}
              total_pages={@records_total_pages}
              total_count={@records_count}
              on_prev="records_prev"
              on_next="records_next"
            />
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Event Handlers
  # ---------------------------------------------------------------------------

  event("prev_page")
  @impl true
  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> reload_groups()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> reload_groups()}

  event("leaderboards_page_size", size: :string)

  def handle_event("leaderboards_page_size", %{"size" => size}, socket),
    do: {:noreply, socket |> LiveHelpers.put_page_size(size) |> reload_groups()}

  event("prev_season")

  # No board open (the index, a stale tab, an event sent by hand): no season to move to.
  def handle_event(event, _params, %{assigns: %{slug_leaderboards: []}} = socket)
      # literal-ok: event names, as in the handle_event/3 heads they guard
      when event in ~w(prev_season next_season),
      do: {:noreply, socket}

  def handle_event("prev_season", _, socket) do
    # Go to older season (higher index)
    slug_lbs = socket.assigns.slug_leaderboards
    new_index = min(socket.assigns.current_season_index + 1, length(slug_lbs) - 1)
    leaderboard = Enum.at(slug_lbs, new_index)

    {:noreply, push_patch(socket, to: leaderboard_path(leaderboard, view_params(socket)))}
  end

  event("next_season")

  def handle_event("next_season", _, socket) do
    # Go to newer season (lower index)
    slug_lbs = socket.assigns.slug_leaderboards
    new_index = max(socket.assigns.current_season_index - 1, 0)
    leaderboard = Enum.at(slug_lbs, new_index)

    {:noreply, push_patch(socket, to: leaderboard_path(leaderboard, view_params(socket)))}
  end

  event("view_filter", _target: {:optional, {:list, :string}})
  # A filter picked: the view's URL, its tab kept and the filters after the
  # changed one let go (their values depend on it).
  def handle_event(
        "view_filter",
        %{"_target" => [field]} = params,
        %{assigns: %{picked: _}} = socket
      ) do
    %{tab: tab, picked: picked} = socket.assigns
    before = Enum.take_while(picked, fn {f, _} -> f != field end)
    value = params[field]

    picked =
      if value in [nil, ""],
        do: before,
        else: Enum.reverse([{field, value} | Enum.reverse(before)])

    {:noreply,
     push_patch(socket,
       to:
         leaderboard_path(
           socket.assigns.selected_leaderboard,
           query(tab, picked, socket.assigns.all_time)
         )
     )}
  end

  def handle_event("view_filter", _params, socket), do: {:noreply, socket}

  event("records_prev")
  # The URL changes, and `handle_params/3` reads the records.
  def handle_event("records_prev", _, socket),
    do: {:noreply, LiveHelpers.prev_page(socket, :records_page)}

  event("records_next")

  def handle_event("records_next", _, socket),
    do: {:noreply, LiveHelpers.next_page(socket, :records_page)}

  event("player", id: :uuid)
  # Another player's row: their window (`row_player/1`).
  def handle_event("player", %{"id" => id}, socket) do
    PlayerWindow.open(player_window(), id)
    {:noreply, socket}
  end

  event("search", search: :string)

  def handle_event("search", %{"search" => term}, socket) do
    {:noreply, assign(socket, records_search: term, records_page: 1)}
  end

  @impl true
  # The reader blocked or unblocked a row's player (`PlayerWindow`): their
  # row is drawn again, the rows as they were read. Nothing else told changes
  # what is drawn here.
  def handle_info({PlayerWindow, _window, {:blocked, user_id}}, socket),
    do: {:noreply, update(socket, :blocked, &MapSet.put(&1, user_id))}

  def handle_info({PlayerWindow, _window, {:unblocked, user_id}}, socket),
    do: {:noreply, update(socket, :blocked, &MapSet.delete(&1, user_id))}

  def handle_info(_message, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp reload_groups(socket) do
    page = socket.assigns[:page] || 1
    page_size = socket.assigns[:page_size] || 25

    groups = Leaderboards.list_leaderboard_groups(page: page, page_size: page_size)
    count = Leaderboards.count_leaderboard_groups()
    total_pages = max(1, LiveHelpers.total_pages(count, page_size))

    socket
    |> assign(:groups, ContentText.translate(groups))
    |> assign(:count, count)
    |> assign(:total_pages, total_pages)
  end

  defp reload_records(socket) do
    lb = socket.assigns.selected_leaderboard
    page = socket.assigns[:records_page] || 1
    page_size = 25
    search = socket.assigns[:records_search] || ""

    key = socket.assigns[:record_key] || ""
    all_time = socket.assigns[:all_time] == true

    records =
      Leaderboards.list_records(lb.id,
        key: key,
        page: page,
        page_size: page_size,
        search: search,
        all_time: all_time
      )

    count = Leaderboards.count_records(lb.id, key: key, search: search, all_time: all_time)
    total_pages = max(1, LiveHelpers.total_pages(count, page_size))

    socket
    |> assign(:records, records)
    |> assign(
      :blocked,
      Friends.blocked_ids(
        Scope.user_id(socket.assigns[:current_scope]),
        Enum.map(records, & &1.user_id)
      )
    )
    |> assign(:records_count, count)
    |> assign(:records_total_pages, total_pages)
  end

  # The page's one player window.
  defp player_window, do: "player-window"

  attr :record, :map, required: true
  attr :leaderboard, :any, required: true
  attr :view, :any, required: true
  attr :current_user_id, :any, required: true
  attr :blocked, :any, required: true, doc: "the rows' players the reader blocked"

  # A row's player. Another player's is a button for a signed-in reader:
  # their window; one the reader blocked is drawn with no name
  # (`PlayerWindow.blocked_card/1`).
  defp row_player(%{record: record, current_user_id: me} = assigns) do
    other? = is_binary(me) and is_binary(record.user_id) and record.user_id != me

    assigns =
      assign(assigns,
        other?: other?,
        blocked?: other? and MapSet.member?(assigns.blocked, record.user_id)
      )

    ~H"""
    <button
      :if={@other?}
      type="button"
      phx-click="player"
      phx-value-id={@record.user_id}
      aria-haspopup="dialog"
      class="-m-1 flex max-w-full min-w-0 cursor-pointer rounded-field p-1 text-start hover:bg-base-content/5"
    >
      <PlayerWindow.blocked_card :if={@blocked?} class="max-w-[28ch]" />
      <.row_card :if={!@blocked?} {assigns} />
    </button>
    <.row_card :if={!@other?} {assigns} />
    """
  end

  attr :record, :map, required: true
  attr :leaderboard, :any, required: true
  attr :view, :any, required: true
  attr :current_user_id, :any, required: true

  # A label-only record (an external scoreboard entry) has no user behind
  # it: the card draws the person icon, or the host's mark for it
  # (`row_avatar/2`).
  defp row_card(assigns) do
    ~H"""
    <.player_card
      user={@record.user}
      avatar={LeaderboardViews.row_avatar(@leaderboard, @record)}
      name={@record.label || LiveHelpers.public_user_name(@record.user || @record.user_id)}
      subtitle={row_subtitle(@view, @leaderboard, @record)}
      you={@record.user_id != nil and @record.user_id == @current_user_id}
      class="max-w-[28ch]"
    />
    """
  end

  attr :action, :any, required: true, doc: "`Leaderboards.host_action/2`'s `{label, path}`"
  attr :locale, :string, required: true
  attr :class, :any, default: nil

  # Where the board is climbed: the host's page, in the reader's locale.
  defp action_button(assigns) do
    ~H"""
    <.link
      href={GamendWeb.HostLayouts.localized_href(elem(@action, 1), @locale)}
      class={["btn btn-primary btn-sm", @class]}
    >
      {elem(@action, 0)}
    </.link>
    """
  end

  # Registering keeps the guest's account and its records, which the board
  # then lists (`Gamend.Accounts.upgrade_anonymous_user_and_deliver/4`).
  defp register_href(locale),
    do: GamendWeb.HostLayouts.localized_href(~p"/users/register", locale)

  defp get_user_record(socket, leaderboard_id, key, all_time) do
    case socket.assigns[:current_scope] do
      %{user_id: user_id} when is_binary(user_id) ->
        case Leaderboards.get_user_record(leaderboard_id, user_id,
               key: key,
               all_time: all_time
             ) do
          {:ok, record} -> record
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp load_leaderboard(socket, leaderboard, params) do
    # Load all leaderboards with same slug for season navigation
    slug_leaderboards = Leaderboards.list_leaderboards_by_slug(leaderboard.slug)
    current_index = Enum.find_index(slug_leaderboards, &(&1.id == leaderboard.id)) || 0

    all_time =
      params["period"] == FilterValue.everything() and Leaderboards.all_time?(leaderboard)

    {view, tab, picked, key} = view_for(leaderboard, params, all_time)
    user_record = get_user_record(socket, leaderboard.id, key, all_time)
    period_tabs = period_tabs(leaderboard, slug_leaderboards, tab, picked, all_time)
    leaderboard = ContentText.translate(leaderboard)

    {:noreply,
     socket
     |> SeoTitle.assign_page_title(leaderboard.title)
     |> assign(:selected_leaderboard, leaderboard)
     |> assign(:slug_leaderboards, ContentText.translate(slug_leaderboards))
     |> assign(:current_season_index, current_index)
     |> assign(:user_record, user_record)
     |> assign(:view, view)
     |> assign(:tab, tab)
     |> assign(:picked, picked)
     |> assign(:record_key, key)
     |> assign(:all_time, all_time)
     |> assign(:period_tabs, period_tabs)
     |> assign(
       :board_action,
       Leaderboards.host_action(
         leaderboard.slug,
         Scope.user_id(socket.assigns[:current_scope])
       )
     )
     |> reload_records()}
  end

  # Returns the appropriate URL for a leaderboard:
  # - Active leaderboards use slug-only: /leaderboards/weekly_kills
  # - Historical leaderboards use slug/id: /leaderboards/weekly_kills/123
  defp leaderboard_path(leaderboard, params) do
    path =
      if Leaderboard.active?(leaderboard) do
        ~p"/leaderboards/#{leaderboard.slug}"
      else
        ~p"/leaderboards/#{leaderboard.slug}/#{leaderboard.id}"
      end

    case view_query(params) do
      "" -> path
      query -> path <> "?" <> query
    end
  end

  # ---------------------------------------------------------------------------
  # Views (`GamendWeb.LeaderboardViews`)
  # ---------------------------------------------------------------------------

  # A board's view from the URL: its declared views, the tab, the picked key
  # filters and the key they read. A board with one ranking reads `""`.
  defp view_for(leaderboard, params, all_time) do
    case LeaderboardViews.of(leaderboard) do
      nil ->
        {nil, nil, [], ""}

      views ->
        {tab, picked} = LeaderboardViews.pick(leaderboard, views, params, all_time: all_time)

        {view(leaderboard, views, tab, picked, all_time), tab, picked,
         LeaderboardViews.key(tab, picked)}
    end
  end

  # What the controls draw: the tabs, and each key filter with its values
  # (sorted by name) while the filters before it are picked.
  defp view(leaderboard, views, tab, picked, all_time) do
    tabs =
      for key <- views.tabs do
        %{
          key: key,
          label: LeaderboardViews.tab_label(leaderboard, key),
          icon: LeaderboardViews.tab_icon(leaderboard, key),
          active: key == tab,
          path: leaderboard_path(leaderboard, query(key, [], all_time))
        }
      end

    filters =
      views.filters
      |> Enum.with_index()
      |> Enum.take_while(fn {_field, i} -> i <= length(picked) end)
      |> Enum.map(fn {field, i} ->
        before = Enum.take(picked, i)

        options =
          leaderboard
          |> LeaderboardViews.values(tab, before, all_time: all_time)
          |> Enum.map(&{LeaderboardViews.value_label(leaderboard, field, &1), &1})
          |> Enum.sort_by(&String.downcase(elem(&1, 0)))

        %{
          field: field,
          label: LeaderboardViews.filter_label(leaderboard, field),
          options: options,
          value: picked |> Enum.at(i) |> then(&(&1 && elem(&1, 1)))
        }
      end)
      |> Enum.reject(&(&1.options == []))

    %{views: views, tabs: tabs, filters: filters, picked: picked}
  end

  # The URL's query for a view: the tab, then the picked filters in order,
  # then the period when it is all time. A board without views has no tab.
  defp query(tab, picked, all_time) do
    period = if all_time, do: [{"period", FilterValue.everything()}], else: []
    if tab, do: [{"tab", tab} | picked] ++ period, else: period
  end

  defp view_params(socket) do
    case socket.assigns do
      %{view: %{}, tab: tab, picked: picked} -> query(tab, picked, socket.assigns.all_time)
      _ -> query(nil, [], socket.assigns.all_time)
    end
  end

  # The two periods of a board with an all-time ranking, each leading to the
  # newest season (all time reads every season from it): the season's
  # length, and All time. nil for any other board.
  defp period_tabs(leaderboard, [newest | _], tab, picked, all_time) do
    if Leaderboards.all_time?(leaderboard) do
      [
        %{
          label: period_label(leaderboard),
          active: not all_time,
          path: leaderboard_path(newest, query(tab, picked, false))
        },
        %{
          label: pgettext("leaderboard", "All time"),
          active: all_time,
          path: leaderboard_path(newest, query(tab, picked, true))
        }
      ]
    end
  end

  defp period_tabs(_leaderboard, [], _tab, _picked, _all_time), do: nil

  # A season's name by its length.
  defp period_label(%Leaderboard{starts_at: %DateTime{} = from, ends_at: %DateTime{} = to}) do
    case DateTime.diff(to, from, :day) do
      1 -> pgettext("leaderboard", "Daily")
      7 -> pgettext("leaderboard", "Weekly")
      days when days in 28..31 -> pgettext("leaderboard", "Monthly")
      _ -> pgettext("leaderboard", "Season")
    end
  end

  defp period_label(_leaderboard), do: pgettext("leaderboard", "Season")

  defp view_query(params) when is_list(params), do: URI.encode_query(params)

  # A URL's view carried through a redirect as it came (any parameter but
  # the route's own); `LeaderboardViews.pick/3` drops what the board does not
  # hold.
  defp view_query(params) when is_map(params) do
    params
    |> Map.drop(["slug", "id"])
    |> Enum.filter(&is_binary(elem(&1, 1)))
    |> Enum.sort()
    |> URI.encode_query()
  end

  # The line under a row's name (`player_card/1`): the row's badge, else the
  # player's title (`user_title_text/1`).
  defp row_subtitle(view, leaderboard, record) do
    (view && LeaderboardViews.row_badge(leaderboard, record)) || :title
  end

  attr :view, :map, required: true
  attr :leaderboard, :any, required: true

  # The tabs (one per key) and the key filters, above the reader's rank.
  defp view_controls(assigns) do
    ~H"""
    <div class="mb-6 flex flex-col gap-3 sm:flex-row sm:flex-wrap sm:items-center sm:justify-between">
      <div role="tablist" class="tabs tabs-box flex-wrap w-fit">
        <.link
          :for={tab <- @view.tabs}
          role="tab"
          patch={tab.path}
          aria-selected={to_string(tab.active)}
          class={["tab gap-2", tab.active && "tab-active"]}
        >
          <.icon :if={tab.icon} name={tab.icon} class="size-4" />
          {tab.label}
        </.link>
      </div>
      <form
        :if={@view.filters != []}
        id="leaderboard-view-filters"
        phx-change="view_filter"
        class="flex flex-wrap gap-3"
      >
        <label :for={filter <- @view.filters} class="flex items-center gap-2 text-sm">
          <span class="text-muted">{filter.label}</span>
          <select name={filter.field} class="select select-sm">
            <option value="" selected={is_nil(filter.value)}>{gettext("All")}</option>
            <option
              :for={{label, value} <- filter.options}
              value={value}
              selected={filter.value == value}
            >
              {label}
            </option>
          </select>
        </label>
      </form>
    </div>
    """
  end

  # What the score column is called, and what a value in it means. A board that
  # counts kilometres was headed "Score" and printed a bare `500`, next to a
  # column literally called "Rank" — three different senses of the word on one
  # screen. `metadata` carries the board's own wording; anything without it
  # keeps the generic pair.
  # Stored text, like the board's title: translated in the `content` domain.
  defp score_label(%{metadata: %{"score_label" => label}}) when is_binary(label),
    do: GamendWeb.ContentText.t(label)

  defp score_label(_leaderboard), do: gettext("Score")

  defp format_score(score, %{metadata: %{"score_unit" => unit}}) when is_binary(unit),
    do: "#{format_score(score)} #{unit}"

  defp format_score(score, _leaderboard), do: format_score(score)

  defp format_score(score) when is_integer(score) do
    score
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/.{3}(?=.)/, "\\0,")
    |> String.reverse()
  end

  defp format_score(score), do: to_string(score)
end
