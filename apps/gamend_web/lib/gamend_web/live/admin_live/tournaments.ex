defmodule GamendWeb.AdminLive.Tournaments do
  use GamendWeb, :live_view

  alias Gamend.Tournaments
  alias Gamend.Tournaments.Tournament
  alias GamendWeb.LiveHelpers

  require GamendWeb.FilterValue, as: FilterValue
  require GamendWeb.UrlParam, as: UrlParam

  use GamendWeb.UrlState,
    reload: :reload_view,
    keys: [
      :page,
      :page_size,
      state_filter: [param: UrlParam.state()],
      detail_id: [param: UrlParam.open()],
      detail_page: [],
      detail_bracket: [param: "bracket", type: :integer]
    ]

  require Gamend.Tournaments.TournamentState, as: TournamentState

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page, 1)
      |> assign(:page_size, 25)
      |> assign(:state_filter, FilterValue.everything())
      |> assign(:form, nil)
      |> assign(:selected, nil)
      |> assign(:detail, nil)
      |> assign(:detail_id, nil)
      |> assign(:detail_page, 1)
      |> assign(:detail_bracket, nil)
      |> reload()

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/tournaments" />

        <div class="card bg-base-200">
          <div class="card-body">
            <div class="flex items-center justify-between">
              <h2 class="card-title">Tournaments ({@count})</h2>
              <div class="flex flex-wrap gap-2">
                <%!-- LiveView only sends change events from inputs inside a form. --%>
                <form id="tournaments-state-filter-form" phx-change="filter_state" phx-no-unused-field>
                  <select class="select select-sm" name="state">
                    <option
                      value={FilterValue.everything()}
                      selected={@state_filter == FilterValue.everything()}
                    >
                      All states
                    </option>
                    <option
                      :for={state <- Tournament.states()}
                      value={state}
                      selected={@state_filter == state}
                    >
                      {state}
                    </option>
                  </select>
                </form>
                <button phx-click="new_tournament" class="btn btn-primary btn-sm">
                  <.icon name="hero-plus-solid" class="size-4" /> New tournament
                </button>
              </div>
            </div>

            <div class="overflow-x-auto">
              <table class="table table-sm">
                <thead>
                  <tr>
                    <th>Slug</th>
                    <th>Title</th>
                    <th>State</th>
                    <th>Starts</th>
                    <th>Entries</th>
                    <th>Bracket / Round window</th>
                    <th>Recur</th>
                    <th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={t <- @tournaments}
                    class={clickable_row()}
                    phx-click="open_detail"
                    phx-value-id={t.id}
                  >
                    <td class="font-mono text-xs">{t.slug}</td>
                    <td>
                      <button
                        type="button"
                        phx-click="open_detail"
                        phx-value-id={t.id}
                        class="link link-hover text-left"
                      >
                        {t.title}
                      </button>
                    </td>
                    <td><span class={state_badge(t.state)}>{t.state}</span></td>
                    <td class="text-xs"><.timestamp at={t.starts_at} /></td>
                    <td>{Tournaments.count_entries(t.id)}</td>
                    <td class="text-xs">{t.bracket_size} / {t.round_window_sec}s</td>
                    <td class="font-mono text-xs">{t.recur}</td>
                    <td class="flex gap-1">
                      <button phx-click="edit_tournament" phx-value-id={t.id} class="btn btn-xs">
                        <.icon name="hero-pencil-solid" class="size-4" /> Edit
                      </button>
                      <button
                        phx-click="delete_tournament"
                        phx-value-id={t.id}
                        data-confirm
                        class="btn btn-xs btn-error btn-outline"
                      >
                        <.icon name="hero-trash-solid" class="size-4" /> Delete
                      </button>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <.pagination
              page={@page}
              total_pages={@total_pages}
              total_count={@count}
              on_prev="prev_page"
              on_next="next_page"
              class="mt-2"
            />
          </div>
        </div>

        <div :if={@form} class="card bg-base-200">
          <div class="card-body">
            <h3 class="card-title">
              {if @selected, do: "Edit tournament", else: "New tournament"}
            </h3>
            <.form for={@form} phx-submit="save_tournament" class="grid grid-cols-2 gap-3">
              <.input field={@form[:slug]} label="Slug" />
              <.input field={@form[:title]} label="Title" />
              <.input field={@form[:description]} label="Description" />
              <.input field={@form[:icon_url]} type="text" label="Icon URL (optional)" />
              <.input
                field={@form[:registration_opens_at]}
                type="utc-datetime-local"
                label="Registration opens (optional; empty = immediately)"
              />
              <.input
                field={@form[:starts_at]}
                type="utc-datetime-local"
                label="Starts at (draw; empty = start manually via Draw now)"
              />
              <.input
                field={@form[:ends_at]}
                type="utc-datetime-local"
                label="Ends at (optional hard stop)"
              />
              <.input
                field={@form[:recur]}
                label="Recur cron (optional, e.g. 0 0 * * 6)"
              />
              <.input field={@form[:max_entries]} type="number" label="Max entries (optional)" />
              <.input field={@form[:team_size]} type="number" label="Team size (advisory)" />
              <.input field={@form[:bracket_size]} type="number" label="Bracket size (power of 2)" />
              <.input
                field={@form[:round_window_sec]}
                type="number"
                label="Round window (seconds)"
              />
              <.input
                field={@form[:deadline_policy]}
                type="select"
                label="Deadline policy"
                options={Tournament.deadline_policies()}
              />
              <div class="col-span-2 flex gap-2">
                <button type="submit" class="btn btn-primary btn-sm">
                  <.icon name="hero-check-solid" class="size-4" /> Save
                </button>
                <button type="button" phx-click="cancel_form" class="btn btn-sm">
                  <.icon name="hero-x-mark-solid" class="size-4" /> Cancel
                </button>
              </div>
            </.form>
          </div>
        </div>

        <div :if={@detail} class="card bg-base-200">
          <div class="card-body space-y-4">
            <div class="flex items-center justify-between">
              <h3 class="card-title">
                {@detail.tournament.title}
                <span class={state_badge(@detail.tournament.state)}>
                  {@detail.tournament.state}
                </span>
              </h3>
              <div class="flex flex-wrap gap-2">
                <button
                  :if={@detail.tournament.state == TournamentState.scheduled()}
                  phx-click="force_registration"
                  class="btn btn-surface btn-sm"
                >
                  <.icon name="hero-lock-open-solid" class="size-4" /> Open registration
                </button>
                <button
                  :if={@detail.tournament.state == TournamentState.registration()}
                  phx-click="force_draw"
                  data-confirm
                  class="btn btn-surface btn-sm"
                >
                  <.icon name="hero-play-solid" class="size-4" /> Draw now
                </button>
                <button
                  :if={@detail.tournament.state == TournamentState.running()}
                  phx-click="force_finish"
                  data-confirm
                  class="btn btn-surface btn-sm"
                >
                  <.icon name="hero-flag-solid" class="size-4" /> Finish
                </button>
                <button
                  :if={@detail.tournament.state in ["scheduled", "registration", "running"]}
                  phx-click="force_cancel"
                  data-confirm
                  class="btn btn-sm btn-error btn-outline"
                >
                  <.icon name="hero-x-mark-solid" class="size-4" /> Cancel tournament
                </button>
                <button
                  :if={@detail.tournament.state == TournamentState.cancelled()}
                  phx-click="force_reopen"
                  class="btn btn-surface btn-sm"
                >
                  <.icon name="hero-arrow-uturn-left-solid" class="size-4" /> Reopen
                </button>
                <button phx-click="close_detail" class="btn btn-sm">
                  <.icon name="hero-x-mark-solid" class="size-4" /> Close
                </button>
              </div>
            </div>

            <div>
              <h4 class="font-semibold text-sm mb-1">
                Entries ({@detail.entry_count})
              </h4>
              <div class="overflow-x-auto">
                <table class="table table-xs">
                  <thead>
                    <tr>
                      <th>Leader</th>
                      <th>State</th>
                      <th>Bracket</th>
                      <th>Seed</th>
                      <th>Wins</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={entry <- @detail.entries}>
                      <td class="text-xs">
                        <div class="flex items-center gap-2">
                          <.user_avatar
                            user={@detail.leaders[entry.leader_id]}
                            class="size-6 shrink-0"
                          />
                          {Map.get(@detail.names, entry.leader_id, entry.leader_id)}
                        </div>
                      </td>
                      <td>{entry.state}</td>
                      <td>{entry.bracket_index}</td>
                      <td>{entry.seed}</td>
                      <td>{entry.wins}</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>

            <.pagination
              page={@detail.entry_page}
              total_pages={@detail.entry_pages}
              total_count={@detail.entry_count}
              on_prev="detail_prev"
              on_next="detail_next"
            />

            <div :if={@detail.brackets != []} class="flex items-center gap-2 flex-wrap">
              <span class="text-sm font-semibold">Brackets ({@detail.bracket_count}):</span>
              <button
                :for={b <- @detail.brackets}
                phx-click="select_bracket"
                phx-value-index={b.index}
                class={[
                  "btn btn-xs",
                  if(@detail.selected_bracket == b.index, do: "btn-primary", else: "btn-surface")
                ]}
              >
                {b.index + 1} ({b.size})
              </button>
              <.link
                :if={@detail.selected_bracket != nil}
                navigate={
                  ~p"/tournaments/#{@detail.tournament.id}/brackets/#{@detail.selected_bracket}"
                }
                class="btn btn-surface btn-xs"
              >
                <.icon name="hero-eye-solid" class="size-4" /> View bracket tree →
              </.link>
            </div>

            <.pagination
              page={@detail.bracket_page}
              total_pages={@detail.bracket_pages}
              total_count={@detail.bracket_count}
              on_prev="brackets_prev"
              on_next="brackets_next"
            />

            <div :if={@detail.matches != []}>
              <h4 class="font-semibold text-sm mb-1">
                Matches — bracket {(@detail.selected_bracket || 0) + 1}
              </h4>
              <div class="overflow-x-auto">
                <table class="table table-xs">
                  <thead>
                    <tr>
                      <th>Round</th>
                      <th>Slot</th>
                      <th>A</th>
                      <th>B</th>
                      <th>Winner</th>
                      <th>Deadline</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={match <- @detail.matches}>
                      <td>{match.round}</td>
                      <td>{match.slot}</td>
                      <td class="text-xs">{leader_of(@detail, match.a_entry_id)}</td>
                      <td class="text-xs">{leader_of(@detail, match.b_entry_id)}</td>
                      <td class="text-xs">
                        {if match.winner_entry_id,
                          do: leader_of(@detail, match.winner_entry_id),
                          else: if(match.resolved_at, do: "no winner", else: "—")}
                      </td>
                      <td class="text-xs"><.timestamp at={match.deadline_at} /></td>
                      <td class="flex gap-1">
                        <button
                          :if={match.resolved_at == nil and match.a_entry_id}
                          phx-click="force_resolve"
                          phx-value-match={match.id}
                          phx-value-winner={match.a_entry_id}
                          class="btn btn-surface btn-xs"
                        >
                          A wins
                        </button>
                        <button
                          :if={match.resolved_at == nil and match.b_entry_id}
                          phx-click="force_resolve"
                          phx-value-match={match.id}
                          phx-value-winner={match.b_entry_id}
                          class="btn btn-surface btn-xs"
                        >
                          B wins
                        </button>
                        <button
                          :if={match.resolved_at == nil}
                          phx-click="force_resolve"
                          phx-value-match={match.id}
                          phx-value-winner="no_winner"
                          class="btn btn-xs btn-error btn-outline"
                        >
                          No winner
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ── Events ────────────────────────────────────────────────────────────────

  event("filter_state", state: :string)
  @impl true
  def handle_event("filter_state", %{"state" => state}, socket) do
    {:noreply, socket |> assign(:state_filter, state) |> assign(:page, 1) |> reload()}
  end

  event("prev_page")

  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> reload()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> reload()}

  event("new_tournament")

  def handle_event("new_tournament", _params, socket) do
    changeset =
      Tournaments.change_tournament(%Tournament{
        round_window_sec: 3600,
        bracket_size: 8,
        team_size: 1
      })

    {:noreply, socket |> assign(:selected, nil) |> assign(:form, to_form(changeset))}
  end

  event("edit_tournament", id: :uuid)

  def handle_event("edit_tournament", %{"id" => id}, socket) do
    case Tournaments.get_tournament(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Not found")}

      tournament ->
        {:noreply,
         socket
         |> assign(:selected, tournament)
         |> assign(:form, to_form(Tournaments.change_tournament(tournament)))}
    end
  end

  event("cancel_form")

  def handle_event("cancel_form", _params, socket) do
    {:noreply, socket |> assign(:form, nil) |> assign(:selected, nil)}
  end

  event("save_tournament", tournament: {:schema, Gamend.Tournaments.Tournament})

  def handle_event("save_tournament", %{"tournament" => params}, socket) do
    result =
      case socket.assigns.selected do
        nil -> Tournaments.create_tournament(params)
        tournament -> Tournaments.update_tournament(tournament, params)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved")
         |> assign(:form, nil)
         |> assign(:selected, nil)
         |> reload()}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
  end

  event("delete_tournament", id: :uuid)

  def handle_event("delete_tournament", %{"id" => id}, socket) do
    with %Tournament{} = tournament <- Tournaments.get_tournament(id),
         {:ok, _} <- Tournaments.delete_tournament(tournament) do
      {:noreply, socket |> put_flash(:info, "Deleted") |> assign(:detail, nil) |> reload()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Delete failed")}
    end
  end

  event("open_detail", id: :uuid)

  def handle_event("open_detail", %{"id" => id}, socket) do
    # A bracket the URL named is one of the tournament it opened, not of this one.
    {:noreply, socket |> assign(:detail_bracket, nil) |> load_detail(id)}
  end

  event("close_detail")

  def handle_event("close_detail", _params, socket) do
    {:noreply, assign(socket, detail: nil, detail_id: nil, detail_page: 1, detail_bracket: nil)}
  end

  event("force_registration")

  def handle_event("force_registration", _params, socket) do
    with_detail(socket, fn tournament ->
      Tournaments.update_tournament(tournament, %{state: TournamentState.registration()})
    end)
  end

  event("force_draw")

  def handle_event("force_draw", _params, socket) do
    with_detail(socket, fn tournament ->
      # Pull starts_at to now; the lifecycle pass performs the draw.
      with {:ok, tournament} <-
             Tournaments.update_tournament(tournament, %{starts_at: DateTime.utc_now()}) do
        {:ok, Tournaments.advance_lifecycle(tournament)}
      end
    end)
  end

  event("force_finish")

  def handle_event("force_finish", _params, socket) do
    with_detail(socket, fn tournament ->
      with {:ok, tournament} <-
             Tournaments.update_tournament(tournament, %{ends_at: DateTime.utc_now()}) do
        {:ok, Tournaments.advance_lifecycle(tournament)}
      end
    end)
  end

  event("force_cancel")

  def handle_event("force_cancel", _params, socket) do
    with_detail(socket, &Tournaments.cancel_tournament/1)
  end

  event("detail_prev")

  # No tournament open (a stale tab, an event sent by hand): nothing to page.
  def handle_event(event, _params, %{assigns: %{detail: nil}} = socket)
      # literal-ok: event names, as in the handle_event/3 heads they guard
      when event in ~w(detail_prev detail_next brackets_prev brackets_next select_bracket),
      do: {:noreply, socket}

  def handle_event("detail_prev", _params, socket) do
    d = socket.assigns.detail
    {:noreply, load_detail(socket, d.tournament.id, max(d.entry_page - 1, 1))}
  end

  event("detail_next")

  def handle_event("detail_next", _params, socket) do
    d = socket.assigns.detail
    # Floored at 1: a tournament with no entries has 0 pages.
    {:noreply, load_detail(socket, d.tournament.id, min(d.entry_page + 1, max(d.entry_pages, 1)))}
  end

  event("brackets_prev")

  def handle_event("brackets_prev", _params, socket) do
    {:noreply, turn_brackets(socket, -1)}
  end

  event("brackets_next")

  def handle_event("brackets_next", _params, socket) do
    {:noreply, turn_brackets(socket, 1)}
  end

  event("select_bracket", index: :string)

  def handle_event("select_bracket", %{"index" => index}, socket) do
    d = socket.assigns.detail

    case Gamend.Parse.integer(index) do
      nil ->
        {:noreply, socket}

      index ->
        socket = assign(socket, :detail, Map.put(d, :selected_bracket, index))
        {:noreply, load_detail(socket, d.tournament.id, d.entry_page)}
    end
  end

  event("force_reopen")

  def handle_event("force_reopen", _params, socket) do
    with_detail(socket, &Tournaments.reopen_tournament/1)
  end

  event("force_resolve", match: :uuid, winner: :uuid)

  def handle_event("force_resolve", %{"match" => match_id, "winner" => winner}, socket) do
    verdict = if winner == "no_winner", do: :no_winner, else: winner

    case Tournaments.resolve_match(match_id, verdict) do
      {:ok, _} ->
        {:noreply, refresh_detail(put_flash(socket, :info, "Resolved"))}

      {:error, {:hook_rejected, _} = veto} ->
        {:noreply,
         put_flash(socket, :error, "Resolve refused: " <> LiveHelpers.error_message(veto))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Resolve failed: #{inspect(reason)}")}
    end
  end

  # ── Helpers ───────────────────────────────────────────────────────────────

  defp reload(socket) do
    opts =
      [page: socket.assigns.page, page_size: socket.assigns.page_size]
      |> then(fn opts ->
        case socket.assigns.state_filter do
          FilterValue.everything() -> opts
          state -> Keyword.put(opts, :state, state)
        end
      end)

    count = Tournaments.count_tournaments(Keyword.drop(opts, [:page, :page_size]))

    socket
    |> assign(:tournaments, Tournaments.list_tournaments(opts))
    |> assign(:count, count)
    |> assign(:total_pages, max(LiveHelpers.total_pages(count, socket.assigns.page_size), 1))
  end

  @detail_page_size 25
  @bracket_page_size 25

  # From the URL: the list, and the tournament it has open.
  defp reload_view(socket) do
    %{detail_id: id, detail_page: page} = socket.assigns
    socket = reload(socket)

    case Gamend.Parse.uuid(id) do
      nil -> assign(socket, detail: nil, detail_id: nil, detail_page: 1, detail_bracket: nil)
      id -> load_detail(socket, id, page)
    end
  end

  defp load_detail(socket, id, page \\ 1) do
    case Tournaments.get_tournament(id) do
      nil ->
        put_flash(socket, :error, "Not found")

      tournament ->
        entry_count = Tournaments.count_entries(tournament.id)

        entries =
          Tournaments.list_entries(tournament.id, page: page, page_size: @detail_page_size)

        # What the panel had, while it is still this tournament's.
        shown =
          case socket.assigns.detail do
            %{tournament: %{id: ^id}} = detail -> detail
            _ -> %{}
          end

        selected_bracket = shown[:selected_bracket] || socket.assigns.detail_bracket
        bracket_count = Tournaments.count_brackets(tournament.id)
        bracket_pages = LiveHelpers.total_pages(bracket_count, @bracket_page_size)

        bracket_page =
          LiveHelpers.clamp_page(
            shown[:bracket_page] || page_of_bracket(selected_bracket),
            bracket_pages
          )

        brackets =
          Tournaments.list_brackets(tournament.id,
            page: bracket_page,
            page_size: @bracket_page_size
          )

        # Matches are shown per bracket so a large field stays readable; the
        # bracket tree itself lives on the public page.
        selected_bracket =
          selected_bracket || (List.first(brackets) && List.first(brackets).index)

        matches =
          if selected_bracket,
            do: Tournaments.list_matches(tournament.id, bracket_index: selected_bracket),
            else: []

        names =
          (Enum.map(entries, & &1.leader_id) ++
             Enum.flat_map(matches, &[&1.a_entry_id, &1.b_entry_id, &1.winner_entry_id]))
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq()
          |> entry_names(tournament.id)

        assign(socket, :detail, %{
          tournament: tournament,
          entries: entries,
          entry_count: entry_count,
          entry_page: page,
          entry_pages: LiveHelpers.total_pages(entry_count, @detail_page_size),
          brackets: brackets,
          bracket_count: bracket_count,
          bracket_page: bracket_page,
          bracket_pages: bracket_pages,
          selected_bracket: selected_bracket,
          matches: matches,
          names: names,
          leaders: Gamend.Accounts.users_by_ids(Enum.map(entries, & &1.leader_id))
        })
    end
  end

  # Only the buttons move: the matches stay those of the selected bracket.
  defp turn_brackets(socket, step) do
    d = socket.assigns.detail

    socket
    |> assign(:detail, %{d | bracket_page: d.bracket_page + step})
    |> load_detail(d.tournament.id, d.entry_page)
  end

  # Brackets are numbered from 0 with no gaps, so an index says its page.
  defp page_of_bracket(nil), do: 1
  defp page_of_bracket(index), do: div(index, @bracket_page_size) + 1

  # Maps both entry ids and user ids to a display label, so match rows and
  # entry rows can share one lookup.
  defp entry_names(ids, tournament_id) do
    entries = Tournaments.entries_by_id(tournament_id, ids)

    leader_labels =
      entries
      |> Map.values()
      |> Enum.map(& &1.leader_id)
      |> Enum.concat(ids)
      |> Enum.uniq()
      |> Map.new(fn user_id -> {user_id, user_label(user_id)} end)

    Map.new(entries, fn {entry_id, entry} ->
      {entry_id, Map.get(leader_labels, entry.leader_id, entry.leader_id)}
    end)
    |> Map.merge(leader_labels)
  end

  defp user_label(user_id) do
    case Gamend.Accounts.display_label(user_id) do
      "" -> user_id
      label -> label
    end
  end

  defp refresh_detail(socket) do
    case socket.assigns.detail do
      %{tournament: %{id: id}} = d -> load_detail(socket, id, d[:entry_page] || 1)
      _ -> socket
    end
  end

  defp with_detail(socket, fun) do
    case socket.assigns.detail do
      %{tournament: tournament} ->
        case fun.(tournament) do
          {:ok, _} -> {:noreply, socket |> load_detail(tournament.id) |> reload()}
          {:error, reason} -> {:noreply, put_flash(socket, :error, inspect(reason))}
          %Tournament{} -> {:noreply, socket |> load_detail(tournament.id) |> reload()}
        end

      _ ->
        {:noreply, socket}
    end
  end

  defp leader_of(_detail, nil), do: "—"

  defp leader_of(detail, entry_id) do
    Map.get(detail.names, entry_id, "—")
  end

  defp state_badge(state) do
    base = "badge badge-sm ml-2 "

    base <>
      case state do
        TournamentState.running() -> "badge-success"
        TournamentState.registration() -> "badge-info"
        TournamentState.finished() -> "badge-neutral"
        TournamentState.cancelled() -> "badge-error"
        _ -> "badge-ghost"
      end
  end
end
