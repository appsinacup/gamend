defmodule GamendWeb.AdminLive.Reports do
  @moduledoc """
  The report queue (`Gamend.Reports`): what players reported about pages,
  words, other players and anything else a report kind covers, open ones first.

  Each report shows how many open reports share its subject, so twelve people
  flagging one word reads as one problem. Closing a report, as one of its
  kind's statuses (`Gamend.Reports.closing/1`), can send the reporter a reply
  when they had an account; a kind whose fixes happen elsewhere offers an
  export of what the filter shows. A report about a player can also warn,
  or mute or ban them, which closes it as `actioned`. The form that does it is
  the chat queue's too (`GamendWeb.AdminLive.ReportForm`).
  """
  use GamendWeb, :live_view

  alias Gamend.Reports
  alias Gamend.Reports.Notices
  alias Gamend.Reports.Report
  alias GamendWeb.AdminLive.ReportForm
  alias GamendWeb.LiveHelpers
  alias GamendWeb.Reports.KindUI

  require GamendWeb.AdminLive.ReportAction, as: ReportAction

  @filter_keys ~w(status kind topic q subject_ref)

  use GamendWeb.UrlState,
    reload: :reload,
    keys: [:page, :page_size, filters: [keys: @filter_keys]]

  require Gamend.Reports.ReportStatus, as: ReportStatus

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Admin · Reports")
     |> assign(:page, 1)
     |> assign(:page_size, 25)
     |> assign(:filters, %{
       "status" => ReportStatus.open(),
       "kind" => "",
       "topic" => "",
       "q" => ""
     })
     |> assign(:kinds, Reports.kinds())
     |> ReportForm.close()
     |> GamendWeb.UrlState.from_url(params)
     |> reload()}
  end

  event("filter")
  @impl true
  def handle_event("filter", params, socket) do
    filters =
      socket.assigns.filters
      |> Map.merge(Map.take(params, ~w(status kind topic q)))
      |> Map.delete("subject_ref")

    # A topic belongs to a kind; switching kinds drops it.
    filters =
      if filters["kind"] != socket.assigns.filters["kind"],
        do: Map.put(filters, "topic", ""),
        else: filters

    {:noreply, socket |> assign(:filters, filters) |> assign(:page, 1) |> reload()}
  end

  event("group", kind: :string, ref: :string, topic: :string)

  def handle_event("group", %{"kind" => kind, "topic" => topic, "ref" => ref}, socket) do
    filters = %{
      "status" => ReportStatus.open(),
      "kind" => kind,
      "topic" => topic,
      "q" => "",
      "subject_ref" => ref
    }

    {:noreply, socket |> assign(:filters, filters) |> assign(:page, 1) |> reload()}
  end

  event("prev_page")

  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> reload()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> reload()}

  event("page_size", size: :string)

  def handle_event("page_size", %{"size" => size}, socket),
    do: {:noreply, socket |> LiveHelpers.put_page_size(size) |> reload()}

  event("refresh")
  def handle_event("refresh", _params, socket), do: {:noreply, reload(socket)}

  event("open_close",
    id: :uuid,
    status: {:in, List.delete(ReportStatus.all(), ReportStatus.open())}
  )

  def handle_event("open_close", %{"id" => id, "status" => status}, socket) do
    case find(socket, id) do
      nil -> {:noreply, put_flash(socket, :error, gettext("Report not found"))}
      report -> {:noreply, ReportForm.open(socket, form(report, status))}
    end
  end

  event("open_action", id: :uuid, action: {:in, ReportAction.on_player()})

  def handle_event("open_action", %{"id" => id, "action" => action}, socket) do
    report = find(socket, id)

    if report && Reports.player_id(report) do
      form = %{form(report, ReportStatus.actioned()) | action: action, title: nil}
      {:noreply, ReportForm.open(socket, form)}
    else
      {:noreply, put_flash(socket, :error, gettext("Report not found"))}
    end
  end

  event("close_action")
  def handle_event("close_action", _params, socket), do: {:noreply, ReportForm.close(socket)}

  event("form_change")

  def handle_event("form_change", params, socket),
    do: {:noreply, ReportForm.change(socket, params)}

  event("submit_action")

  def handle_event("submit_action", params, socket),
    do: {:noreply, socket |> ReportForm.submit(params, &Reports.resolve/3) |> reload()}

  event("reopen", id: :uuid)

  def handle_event("reopen", %{"id" => id}, socket) do
    socket =
      with %Report{} = report <- find(socket, id),
           {:ok, _report} <- Reports.resolve(report, ReportStatus.open()) do
        put_flash(socket, :info, gettext("Report reopened"))
      else
        _ -> put_flash(socket, :error, gettext("Could not reopen the report"))
      end

    {:noreply, reload(socket)}
  end

  event("delete", id: :uuid)

  def handle_event("delete", %{"id" => id}, socket) do
    socket =
      with %Report{} = report <- find(socket, id),
           {:ok, _report} <- Reports.delete(report) do
        put_flash(socket, :info, gettext("Report deleted"))
      else
        _ -> put_flash(socket, :error, gettext("Could not delete the report"))
      end

    {:noreply, reload(socket)}
  end

  # ── data ─────────────────────────────────────────────────────────────────

  defp reload(socket) do
    filters = socket.assigns.filters

    reports =
      Reports.list(filters, page: socket.assigns.page, page_size: socket.assigns.page_size)

    total = Reports.count(filters)

    socket
    |> assign(:reports, reports)
    |> assign(:groups, Reports.group_counts(reports))
    |> assign(:count, total)
    |> assign(:by_status, Reports.count_by_status())
    |> assign(:total_pages, LiveHelpers.total_pages(total, socket.assigns.page_size))
  end

  # The form that closes `report` as `status`, with nothing done to a player.
  defp form(report, status) do
    ui = ui_for(report)

    %ReportForm{
      report: report,
      status: status,
      title: gettext("Close as %{status}", status: status_label(report, status)),
      player_id: Reports.player_id(report),
      reporter_id: report.user_id,
      email: report.email,
      warning: Notices.default_warning_message(),
      reply:
        KindUI.default_reply(ui, status, report) ||
          Notices.default_reporter_message(status, KindUI.subject_label(ui, report))
    }
  end

  # The close button's words: the kind's own, else core's.
  defp status_label(report, status) do
    KindUI.status_label(ui_for(report), status) ||
      case status do
        ReportStatus.fixed() -> gettext("Fixed")
        ReportStatus.duplicate() -> gettext("Duplicate")
        ReportStatus.actioned() -> gettext("Action taken")
        ReportStatus.dismissed() -> gettext("Dismissed")
        _wontfix -> gettext("Won't fix")
      end
  end

  defp status_icon(status) when status in [ReportStatus.fixed(), ReportStatus.actioned()],
    do: "hero-check-solid"

  defp status_icon(ReportStatus.duplicate()), do: "hero-document-duplicate-solid"
  defp status_icon(_status), do: "hero-x-mark-solid"

  defp find(socket, id), do: Enum.find(socket.assigns.reports, &(&1.id == id))

  defp ui_for(%Report{kind: kind}) do
    case Reports.kind(kind) do
      nil -> nil
      mod -> Reports.ui(mod)
    end
  end

  defp selected_kind(filters), do: Reports.kind(filters["kind"])

  defp export_path(filters) do
    query =
      filters
      |> Map.take(~w(status topic q subject_ref))
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)

    "/admin/reports/export/#{filters["kind"]}?" <> URI.encode_query(query)
  end

  defp status_class(ReportStatus.open()), do: "badge-warning"
  defp status_class(ReportStatus.fixed()), do: "badge-success"
  defp status_class(ReportStatus.actioned()), do: "badge-error"
  defp status_class(_status), do: "badge-ghost"

  defp user_label(%{user: %Gamend.Accounts.User{} = user}), do: user_display(user)
  defp user_label(_report), do: gettext("Visitor")

  # A kind's `data` is any JSON it chose (feedback stores its ratings as a
  # map, `%{"ship" => 5}`), so a value is drawn as text whatever its shape:
  # a map as `key: value` pairs, a list joined.
  defp data_value(value) when is_binary(value), do: value

  defp data_value(%{} = value),
    do: Enum.map_join(value, ", ", fn {key, item} -> "#{key}: #{data_value(item)}" end)

  defp data_value(value) when is_list(value), do: Enum.map_join(value, ", ", &data_value/1)
  defp data_value(nil), do: ""
  defp data_value(value), do: to_string(value)

  # ── render ───────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <.admin_header page="/admin/reports" />

      <div class="card bg-base-200">
        <div class="card-body space-y-3">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <h2 class="card-title">{gettext("Reports")} ({@count})</h2>
            <div class="flex gap-2">
              <.link
                :if={selected_kind(@filters) && KindUI.export?(Reports.ui(selected_kind(@filters)))}
                href={export_path(@filters)}
                class="btn btn-surface btn-sm"
              >
                <.icon name="hero-arrow-down-tray-solid" class="size-4" /> {gettext("Export")}
              </.link>
              <button phx-click="refresh" class="btn btn-ghost btn-sm">
                <.icon name="hero-arrow-path-solid" class="size-4" />
                {gettext("Refresh")}
              </button>
            </div>
          </div>

          <p class="text-sm text-muted">
            {gettext(
              "What players reported about pages, content and other players, from /report and the game. Open: %{open}, fixed: %{fixed}.",
              open: Map.get(@by_status, "open", 0),
              fixed: Map.get(@by_status, "fixed", 0)
            )}
          </p>

          <form
            phx-change="filter"
            phx-submit="filter"
            phx-no-unused-field
            id="reports-filter-form"
            class="flex flex-wrap gap-2"
          >
            <select name="status" class="select select-sm">
              <option value="">{gettext("Any status")}</option>
              <option
                :for={status <- Report.statuses()}
                value={status}
                selected={@filters["status"] == status}
              >
                {status}
              </option>
            </select>
            <select name="kind" class="select select-sm">
              <option value="">{gettext("Any kind")}</option>
              <option
                :for={kind <- @kinds}
                value={kind.key()}
                selected={@filters["kind"] == kind.key()}
              >
                {kind.key()}
              </option>
            </select>
            <select
              :if={selected_kind(@filters) && selected_kind(@filters).topics() != []}
              name="topic"
              class="select select-sm"
            >
              <option value="">{gettext("Any topic")}</option>
              <option
                :for={topic <- selected_kind(@filters).topics()}
                value={topic}
                selected={@filters["topic"] == topic}
              >
                {topic}
              </option>
            </select>
            <input
              type="search"
              name="q"
              value={@filters["q"]}
              placeholder={gettext("Search text, subject or email")}
              phx-debounce="300"
              class="input input-sm w-72"
            />
            <button
              :if={@filters["subject_ref"]}
              type="button"
              phx-click="filter"
              phx-value-status={@filters["status"]}
              class="btn btn-ghost btn-sm"
            >
              {@filters["subject_ref"]} <.icon name="hero-x-mark-solid" class="size-4" />
            </button>
          </form>

          <div :if={@reports == []} class="py-8 text-center text-muted">
            {gettext("No reports.")}
          </div>

          <div class="space-y-3">
            <article
              :for={report <- @reports}
              id={"report-#{report.id}"}
              class="rounded-box border border-base-300 bg-base-100 p-4 space-y-3"
            >
              <div class="flex flex-wrap items-center gap-2 text-sm">
                <span class="badge badge-sm badge-neutral">{report.kind}</span>
                <span :if={report.topic} class="badge badge-sm badge-outline">
                  {KindUI.topic_label(ui_for(report), report.topic)}
                </span>
                <span class={["badge badge-sm", status_class(report.status)]}>{report.status}</span>
                <button
                  :if={(@groups[Reports.group_key(report)] || 0) > 1}
                  type="button"
                  phx-click="group"
                  phx-value-kind={report.kind}
                  phx-value-topic={report.topic || ""}
                  phx-value-ref={report.subject_ref}
                  class="badge badge-sm badge-error"
                  title={gettext("Show the open reports on this")}
                >
                  ×{@groups[Reports.group_key(report)]}
                </button>
                <span class="text-muted">
                  <.timestamp at={report.inserted_at} />
                </span>
              </div>

              <div>
                <%= if KindUI.admin_subject?(ui_for(report)) do %>
                  {ui_for(report).admin_subject(%{report: report})}
                <% else %>
                  <span class="font-mono text-sm">{report.subject_ref}</span>
                <% end %>
              </div>

              <dl :if={report.data != %{}} class="grid grid-cols-[auto_1fr] gap-x-3 text-sm">
                <%= for {key, value} <- report.data do %>
                  <dt class="text-muted">{key}</dt>
                  <dd class="break-words">{data_value(value)}</dd>
                <% end %>
              </dl>

              <p :if={report.description} class="whitespace-pre-line break-words">
                {report.description}
              </p>

              <div :if={Report.files(report) != []} class="flex flex-wrap gap-2">
                <a
                  :for={{_file, n} <- Enum.with_index(Report.files(report), 1)}
                  href={"/admin/reports/#{report.id}/attachments/#{n}"}
                  target="_blank"
                >
                  <img
                    src={"/admin/reports/#{report.id}/attachments/#{n}"}
                    alt={gettext("Screenshot %{n}", n: n)}
                    loading="lazy"
                    class="h-32 rounded-box border border-base-300 object-contain"
                  />
                </a>
              </div>

              <div class="flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted">
                <span class="inline-flex items-center gap-1">
                  <.user_avatar
                    :if={match?(%Gamend.Accounts.User{}, report.user)}
                    user={report.user}
                    class="size-4 shrink-0"
                  />
                  {user_label(report)}
                  <span :if={report.user_id} class="font-mono">{report.user_id}</span>
                </span>
                <a :if={report.email} href={"mailto:" <> report.email} class="link">{report.email}</a>
                <span :if={report.locale}>{report.locale}</span>
                <span>{report.source}</span>
                <span :if={report.client["viewport"]}>{report.client["viewport"]}</span>
                <span
                  :if={report.client["user_agent"]}
                  class="max-w-md truncate"
                  title={report.client["user_agent"]}
                >
                  {report.client["user_agent"]}
                </span>
              </div>

              <div :if={report.status != ReportStatus.open()} class="text-xs text-muted">
                {gettext("Closed")}
                <span :if={report.resolved_by_user} class="inline-flex items-center gap-1">
                  {gettext("by")}
                  <.user_avatar user={report.resolved_by_user} class="size-4 shrink-0" />
                  {user_display(report.resolved_by_user)}
                </span>
                <span :if={report.resolution_note}>— {report.resolution_note}</span>
              </div>

              <div class="flex flex-wrap justify-end gap-1">
                <%= if report.status == ReportStatus.open() do %>
                  <ReportForm.player_buttons :if={Reports.player_id(report)} report_id={report.id} />
                  <button
                    :for={{status, n} <- Enum.with_index(Reports.closing(Reports.kind(report.kind)))}
                    phx-click="open_close"
                    phx-value-id={report.id}
                    phx-value-status={status}
                    class={["btn btn-xs", if(n == 0, do: "btn-primary", else: "btn-surface")]}
                  >
                    <.icon name={status_icon(status)} class="size-4" />
                    {status_label(report, status)}
                  </button>
                <% else %>
                  <button phx-click="reopen" phx-value-id={report.id} class="btn btn-surface btn-xs">
                    <.icon name="hero-arrow-uturn-left-solid" class="size-4" />
                    {gettext("Reopen")}
                  </button>
                <% end %>
                <button
                  phx-click="delete"
                  phx-value-id={report.id}
                  data-confirm
                  class="btn btn-outline btn-error btn-xs"
                >
                  <.icon name="hero-trash-solid" class="size-4" />
                  {gettext("Delete")}
                </button>
              </div>
            </article>
          </div>

          <div class="mt-4 flex justify-center">
            <.pagination
              page={@page}
              total_pages={@total_pages}
              total_count={@count}
              page_size={@page_size}
              on_prev="prev_page"
              on_next="next_page"
              on_page_size="page_size"
            />
          </div>
        </div>
      </div>

      <ReportForm.modal id="report-close-form" form={@report_form}>
        {KindUI.subject_label(ui_for(@report_form.report), @report_form.report)}
      </ReportForm.modal>
    </Layouts.app>
    """
  end
end
