defmodule GamendWeb.AdminLive.ChatReports do
  @moduledoc """
  The chat report queue: what players — and the word filter — reported, newest
  first. A moderator claims a report for review, then dismisses it, deletes the
  message, or warns, mutes or bans the player; every action resolves the report
  and can notify both the player and the reporter. The form that does it is the
  other queue's too (`GamendWeb.AdminLive.ReportForm`).
  """
  use GamendWeb, :live_view

  alias Gamend.Chat
  alias Gamend.Chat.Moderation.Notices
  alias Gamend.Chat.Report
  alias Gamend.Reports.Notices, as: ReportNotices
  alias GamendWeb.AdminLive.ReportForm
  alias GamendWeb.LiveHelpers

  require GamendWeb.AdminLive.ReportAction, as: ReportAction
  require GamendWeb.UrlParam, as: UrlParam

  use GamendWeb.UrlState,
    reload: :reload,
    keys: [
      :page,
      :page_size,
      status_filter: [param: UrlParam.status()],
      user_filter: [param: UrlParam.reported_user_id()]
    ]

  require Gamend.Chat.ChatReportStatus, as: ChatReportStatus

  @impl true
  def mount(params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Admin · Chat reports")
      |> assign(:page, 1)
      |> assign(:page_size, 25)
      |> assign(:status_filter, "")
      |> assign(:user_filter, "")
      |> ReportForm.close()
      |> GamendWeb.UrlState.from_url(params)
      |> reload()

    {:ok, socket}
  end

  event("filter")
  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:status_filter, param(params, UrlParam.status(), ""))
     |> assign(:user_filter, param(params, UrlParam.reported_user_id(), ""))
     |> assign(:page, 1)
     |> reload()}
  end

  event("filter_user", id: :uuid)

  def handle_event("filter_user", %{"id" => id}, socket) do
    {:noreply, socket |> assign(:user_filter, id) |> assign(:page, 1) |> reload()}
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

  event("review", id: :uuid)

  def handle_event("review", %{"id" => id}, socket) do
    socket =
      case find_report(socket, id) do
        nil -> put_flash(socket, :error, gettext("Report not found"))
        report -> review(socket, report)
      end

    {:noreply, reload(socket)}
  end

  event("open_action", action: {:in, ReportAction.all()}, id: :uuid)

  def handle_event("open_action", %{"id" => id, "action" => action}, socket) do
    socket =
      case find_report(socket, id) do
        nil -> put_flash(socket, :error, gettext("Report not found"))
        report -> open_action(socket, action, report)
      end

    {:noreply, reload(socket)}
  end

  event("close_action")
  def handle_event("close_action", _params, socket), do: {:noreply, ReportForm.close(socket)}

  event("form_change")

  def handle_event("form_change", params, socket),
    do: {:noreply, ReportForm.change(socket, params)}

  event("submit_action")

  def handle_event("submit_action", params, socket),
    do: {:noreply, socket |> submit(params) |> reload()}

  # ── actions ───────────────────────────────────────────────────────────────

  defp review(socket, report) do
    case Chat.review_report(report) do
      {:ok, _report} -> put_flash(socket, :info, gettext("Report under review"))
      {:error, _reason} -> put_flash(socket, :error, gettext("Could not claim the report"))
    end
  end

  defp open_action(socket, action, report) do
    socket = ReportForm.open(socket, form(action, report))

    # A filter-filed report has nobody to reply to, so dismiss and delete have
    # nothing to compose and run in the same click.
    if is_nil(report.reporter_id) and action not in ReportAction.on_player(),
      do: submit(socket, %{}),
      else: socket
  end

  defp submit(socket, params), do: ReportForm.submit(socket, params, &Chat.resolve_report/3)

  defp form(action, report) do
    status =
      if action == ReportAction.dismiss(),
        do: ChatReportStatus.dismissed(),
        else: ChatReportStatus.actioned()

    %ReportForm{
      report: report,
      action: action,
      status: status,
      player_id: report.reported_user_id,
      reporter_id: report.reporter_id,
      reason: gettext("Chat report %{id}", id: report.id),
      warning: Notices.default_warning_message(report.content_snapshot),
      reply: ReportNotices.default_reporter_message(status)
    }
  end

  # ── data ──────────────────────────────────────────────────────────────────

  defp reload(socket) do
    filters = %{
      "status" => Gamend.Parse.blank_to_nil(socket.assigns.status_filter),
      "reported_user_id" => Gamend.Parse.blank_to_nil(socket.assigns.user_filter)
    }

    reports =
      Chat.list_reports(filters,
        page: socket.assigns.page,
        page_size: socket.assigns.page_size
      )

    total = Chat.count_reports(filters)

    socket
    |> assign(:reports, reports)
    |> assign(:count, total)
    |> assign(:total_pages, LiveHelpers.total_pages(total, socket.assigns.page_size))
  end

  defp find_report(socket, id), do: Enum.find(socket.assigns.reports, &(&1.id == id))

  defp param(params, key, default) do
    case Map.get(params, key) do
      value when is_binary(value) -> String.trim(value)
      _other -> default
    end
  end

  defp reporter_name(%Report{reporter_id: nil}), do: gettext("Filter")
  defp reporter_name(%Report{reporter: reporter}), do: user_display(reporter)

  defp status_class(ChatReportStatus.open()), do: "badge-warning"
  defp status_class(ChatReportStatus.reviewing()), do: "badge-info"
  defp status_class(ChatReportStatus.actioned()), do: "badge-error"
  defp status_class(_status), do: "badge-ghost"

  # ── render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <.admin_header page="/admin/chat/reports" />

      <div class="card bg-base-200">
        <div class="card-body">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <h2 class="card-title">{gettext("Chat reports")} ({@count})</h2>
            <button phx-click="refresh" class="btn btn-ghost btn-sm">
              <.icon name="hero-arrow-path-solid" class="size-4" />
              {gettext("Refresh")}
            </button>
          </div>

          <p class="text-sm text-muted">
            {gettext(
              "Reports players filed about a chat message, plus the ones the word filter files itself. Acting on a report resolves it."
            )}
          </p>

          <form
            phx-change="filter"
            phx-no-unused-field
            id="chat-reports-filter-form"
            class="flex flex-wrap gap-2 my-2"
          >
            <select name="status" class="select select-sm">
              <option value="">{gettext("All")}</option>
              <option
                :for={status <- Report.statuses()}
                value={status}
                selected={@status_filter == status}
              >
                {status}
              </option>
            </select>
            <input
              type="text"
              name="reported_user_id"
              value={@user_filter}
              placeholder={gettext("Filter by reported user ID")}
              phx-debounce="300"
              class="input input-sm w-80 font-mono"
            />
          </form>

          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>{gettext("Reported")}</th>
                  <th>{gettext("Reporter")}</th>
                  <th>{gettext("Message")}</th>
                  <th>{gettext("Reason")}</th>
                  <th>{gettext("Status")}</th>
                  <th>{gettext("Age")}</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={report <- @reports} id={"chat-report-#{report.id}"}>
                  <td>
                    <div class="flex items-center gap-2">
                      <.user_avatar user={report.reported_user} class="size-6 shrink-0" />
                      <div>
                        <button
                          phx-click="filter_user"
                          phx-value-id={report.reported_user_id}
                          class="link link-hover"
                        >
                          {user_display(report.reported_user)}
                        </button>
                        <div class="font-mono text-xs text-muted">
                          {report.reported_user_id}
                        </div>
                      </div>
                    </div>
                  </td>
                  <td>
                    <div class="flex items-center gap-2">
                      <.user_avatar
                        :if={report.reporter_id}
                        user={report.reporter}
                        class="size-6 shrink-0"
                      />
                      {reporter_name(report)}
                    </div>
                  </td>
                  <td class="max-w-xs truncate" title={report.content_snapshot}>
                    {report.content_snapshot}
                  </td>
                  <td class="max-w-xs truncate text-xs" title={report.reason}>{report.reason}</td>
                  <td>
                    <span class={["badge badge-sm", status_class(report.status)]}>
                      {report.status}
                    </span>
                    <div
                      :if={report.resolved_by_user}
                      class="flex items-center gap-1 text-xs text-muted"
                    >
                      {gettext("by")}
                      <.user_avatar user={report.resolved_by_user} class="size-4 shrink-0" />
                      {user_display(report.resolved_by_user)}
                    </div>
                  </td>
                  <td class="text-xs whitespace-nowrap">
                    <.timestamp at={report.inserted_at} />
                  </td>
                  <td class="text-right whitespace-nowrap">
                    <div
                      :if={report.status in ~w(open reviewing)}
                      class="flex flex-wrap justify-end gap-1"
                    >
                      <button
                        :if={report.status == ChatReportStatus.open()}
                        phx-click="review"
                        phx-value-id={report.id}
                        class="btn btn-ghost btn-xs"
                      >
                        <.icon name="hero-eye-solid" class="size-4" />
                        {gettext("Review")}
                      </button>
                      <button
                        phx-click="open_action"
                        phx-value-action={ReportAction.dismiss()}
                        phx-value-id={report.id}
                        class="btn btn-ghost btn-xs"
                      >
                        <.icon name="hero-x-mark-solid" class="size-4" />
                        {gettext("Dismiss")}
                      </button>
                      <%!-- With a reporter to answer, the modal is the confirm step. --%>
                      <button
                        phx-click="open_action"
                        phx-value-action={ReportAction.delete_message()}
                        phx-value-id={report.id}
                        data-confirm={is_nil(report.reporter_id)}
                        class="btn btn-outline btn-error btn-xs"
                      >
                        <.icon name="hero-trash-solid" class="size-4" />
                        {gettext("Delete message")}
                      </button>
                      <ReportForm.player_buttons report_id={report.id} />
                    </div>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <div :if={@reports == []} class="text-center py-8 text-muted">
            {gettext("No reports.")}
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

      <ReportForm.modal id="chat-report-action-form" form={@report_form}>
        <span class="flex items-center gap-2">
          <.user_avatar user={@report_form.report.reported_user} class="size-6 shrink-0" />
          {user_display(@report_form.report.reported_user)}
        </span>
      </ReportForm.modal>
    </Layouts.app>
    """
  end
end
