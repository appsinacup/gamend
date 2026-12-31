defmodule GamendWeb.AdminLive.ReportForm do
  @moduledoc """
  Closing a report from the admin console, the one form of both queues: chat
  reports (`GamendWeb.AdminLive.ChatReports`) and every other kind
  (`GamendWeb.AdminLive.Reports`).

  A queue opens it on a report with `open/2`, keeps it in the
  `report_form` assign, draws `modal/1`, passes what is typed to `change/2`
  and hands `submit/3` the function that closes its report. Warning, muting
  and banning the player, deleting a chat message, the note and the reply to
  the reporter are the same in both.
  """
  use GamendWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3]

  alias Gamend.Accounts.Scope
  alias Gamend.Chat
  alias Gamend.Reports.Notices
  alias GamendWeb.AdminLive.BanForm

  require Gamend.Bans.BanScope, as: BanScope
  require GamendWeb.AdminLive.BanDuration, as: BanDuration
  require GamendWeb.AdminLive.ReportAction, as: ReportAction

  @keys ~w(note notify_reporter reporter_message message notify
           duration days reason scope scope_ref_id)

  @enforce_keys [:report, :status, :reply]
  defstruct [
    :report,
    :status,
    :reply,
    :action,
    :title,
    :player_id,
    :reporter_id,
    :email,
    :warning,
    :error,
    reason: "",
    values: %{}
  ]

  @typedoc """
  The open form. `status` is what the report closes as, `action` what is done
  to the player or the message first (`ReportAction`), nil for nothing.
  `reply` and `warning` are what a box left blank sends.
  """
  @type t :: %__MODULE__{
          report: struct(),
          status: String.t(),
          reply: String.t(),
          action: String.t() | nil,
          title: String.t() | nil,
          player_id: Ecto.UUID.t() | nil,
          reporter_id: Ecto.UUID.t() | nil,
          email: String.t() | nil,
          warning: String.t() | nil,
          error: String.t() | nil,
          reason: String.t(),
          values: map()
        }

  @doc "Open `form` with its boxes filled in."
  @spec open(Phoenix.LiveView.Socket.t(), t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, %__MODULE__{} = form) do
    values =
      Map.merge(
        %{
          "note" => "",
          "notify_reporter" => to_string(form.reporter_id != nil),
          "reporter_message" => form.reply
        },
        action_values(form)
      )

    assign(socket, :report_form, %{form | values: values})
  end

  @doc "No form open."
  @spec close(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def close(socket), do: assign(socket, :report_form, nil)

  @doc "Keep what is typed. Nothing with no form open (a stale tab, an event sent by hand)."
  @spec change(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def change(%{assigns: %{report_form: nil}} = socket, _params), do: socket

  def change(%{assigns: %{report_form: form}} = socket, params) do
    values = Map.merge(form.values, Map.take(params, @keys))
    assign(socket, :report_form, %{form | values: values, error: nil})
  end

  @doc """
  Do what the open form says, then close its report with
  `resolve.(report, status, attrs)` (`Gamend.Reports.resolve/3` or
  `Gamend.Chat.resolve_report/3`).

  A ban, a mute or a deletion goes first: refused (a bad number of days, an
  admin's account), it leaves the report open and the form as typed. A warning
  goes last, so of two moderators only the one who closed the report sends it.
  """
  @spec submit(Phoenix.LiveView.Socket.t(), map(), (struct(), String.t(), map() ->
                                                      {:ok, struct()} | {:error, term()})) ::
          Phoenix.LiveView.Socket.t()
  def submit(socket, params, resolve) do
    socket = change(socket, params)

    case socket.assigns.report_form do
      nil ->
        socket

      form ->
        admin_id = Scope.user_id(socket.assigns.current_scope)

        case act(form.action, form, admin_id) do
          :ok -> resolve(socket, form, admin_id, resolve)
          {:error, message} -> assign(socket, :report_form, %{form | error: message})
        end
    end
  end

  defp resolve(socket, %{values: values} = form, admin_id, resolve) do
    attrs = %{
      "note" => typed(values["note"], note(form.action)),
      "message" =>
        if(values["notify_reporter"] == "true", do: typed(values["reporter_message"], form.reply)),
      "resolved_by" => admin_id
    }

    case resolve.(form.report, form.status, attrs) do
      {:ok, _report} ->
        if form.action == ReportAction.warn(),
          do: Notices.warn_player(form.player_id, typed(values["message"], form.warning))

        socket |> close() |> put_flash(:info, done(form.action))

      {:error, :status_changed} ->
        socket
        |> close()
        |> put_flash(:error, changed(form.action))

      {:error, _reason} ->
        put_flash(socket, :error, gettext("Could not close the report"))
    end
  end

  defp act(ReportAction.ban(), form, admin_id),
    do: place(:account, form, admin_id)

  defp act(ReportAction.mute(), %{values: values} = form, admin_id) do
    if values["scope"] != BanScope.global() and typed(values["scope_ref_id"], nil) == nil,
      do: {:error, gettext("A scoped mute needs the lobby, group or party id.")},
      else: place(:chat, form, admin_id)
  end

  # Already deleted, the message is as gone as the report wants it.
  defp act(ReportAction.delete_message(), %{report: %{message_id: id}}, _admin_id)
       when is_binary(id) do
    case Chat.admin_delete_message(id) do
      {:error, reason} when reason != :not_found ->
        {:error, gettext("Could not delete the message")}

      _gone ->
        :ok
    end
  end

  defp act(_action, _form, _admin_id), do: :ok

  defp place(kind, form, admin_id) do
    with {:ok, _ban} <- BanForm.place(kind, form.player_id, form.values, admin_id), do: :ok
  end

  defp action_values(%{action: ReportAction.warn()} = form), do: %{"message" => form.warning}

  defp action_values(%{action: ReportAction.ban()} = form),
    do: %{BanForm.empty() | "reason" => form.reason}

  defp action_values(%{action: ReportAction.mute()} = form) do
    BanForm.empty()
    |> Map.merge(BanForm.chat_defaults())
    |> Map.merge(%{"duration" => BanDuration.permanent(), "reason" => form.reason})
  end

  defp action_values(_form), do: %{}

  defp typed(value, default),
    do: Gamend.Parse.blank_to_nil(String.trim(value || "")) || default

  defp title(ReportAction.warn()), do: gettext("Warn player")
  defp title(ReportAction.mute()), do: gettext("Mute player")
  defp title(ReportAction.ban()), do: gettext("Ban player")
  defp title(ReportAction.dismiss()), do: gettext("Dismiss report")
  defp title(ReportAction.delete_message()), do: gettext("Delete message")
  defp title(nil), do: gettext("Close report")

  defp icon_name(ReportAction.warn()), do: "hero-exclamation-triangle-solid"
  defp icon_name(ReportAction.mute()), do: "hero-speaker-x-mark-solid"
  defp icon_name(ReportAction.ban()), do: "hero-no-symbol-solid"
  defp icon_name(ReportAction.delete_message()), do: "hero-trash-solid"
  defp icon_name(_close), do: "hero-x-mark-solid"

  defp done(ReportAction.warn()), do: gettext("Player warned")
  defp done(ReportAction.mute()), do: gettext("Player muted")
  defp done(ReportAction.ban()), do: gettext("Player banned")
  defp done(ReportAction.dismiss()), do: gettext("Report dismissed")
  defp done(ReportAction.delete_message()), do: gettext("Message deleted")
  defp done(nil), do: gettext("Report closed")

  # Someone else closed the report meanwhile. What went first (`act/3`) stands.
  defp changed(action)
       when action in [ReportAction.ban(), ReportAction.mute(), ReportAction.delete_message()],
       do: gettext("%{done}, but someone else changed this report first", done: done(action))

  defp changed(_action), do: gettext("Someone else changed this report first")

  # What the note says when the moderator wrote none.
  defp note(ReportAction.warn()), do: gettext("Warned from the report queue")
  defp note(ReportAction.mute()), do: gettext("Muted from the report queue")
  defp note(ReportAction.ban()), do: gettext("Banned from the report queue")
  defp note(ReportAction.dismiss()), do: gettext("Dismissed from the report queue")
  defp note(ReportAction.delete_message()), do: gettext("Message deleted from the report queue")
  defp note(nil), do: nil

  attr :report_id, :string, required: true

  @doc "Warn, Mute and Ban, for a report about a player. They push `open_action`."
  def player_buttons(assigns) do
    ~H"""
    <button
      :for={action <- ReportAction.on_player()}
      phx-click="open_action"
      phx-value-action={action}
      phx-value-id={@report_id}
      class="btn btn-outline btn-warning btn-xs"
    >
      <.icon name={icon_name(action)} class="size-4" />
      {title(action)}
    </button>
    """
  end

  attr :id, :string, required: true, doc: "the form's id"
  attr :form, :any, required: true, doc: "the `report_form` assign"
  slot :inner_block, doc: "who or what the report is about"

  @doc "The dialog. It pushes `form_change`, `submit_action` and `close_action`."
  def modal(assigns) do
    ~H"""
    <div :if={@form} class="modal modal-open">
      <div class="modal-box">
        <.pop_head title={@form.title || title(@form.action)} phx-click="close_action" />
        <div class="mt-1 text-sm text-muted">{render_slot(@inner_block)}</div>

        <form
          phx-submit="submit_action"
          phx-change="form_change"
          phx-no-unused-field
          id={@id}
          class="mt-3 space-y-3"
        >
          <div
            :if={@form.action in [ReportAction.ban(), ReportAction.mute()]}
            class="flex flex-wrap items-end gap-2"
          >
            <BanForm.fields form={@form.values} />
            <BanForm.chat_fields :if={@form.action == ReportAction.mute()} form={@form.values} />
          </div>

          <div :if={@form.action == ReportAction.warn()}>
            <label class="label text-xs" for={"#{@id}-message"}>
              {gettext("Message to the player")}
            </label>
            <textarea
              id={"#{@id}-message"}
              name="message"
              rows="3"
              placeholder={gettext("Blank sends the default notice")}
              class="textarea w-full text-sm"
            >{@form.values["message"]}</textarea>
          </div>

          <div>
            <label class="label text-xs" for={"#{@id}-note"}>{gettext("Note (admins only)")}</label>
            <input
              type="text"
              id={"#{@id}-note"}
              name="note"
              value={@form.values["note"]}
              class="input input-sm w-full"
            />
          </div>

          <div :if={@form.reporter_id}>
            <label class="label cursor-pointer justify-start gap-2 text-sm">
              <input type="hidden" name="notify_reporter" value="false" />
              <input
                type="checkbox"
                name="notify_reporter"
                value="true"
                checked={@form.values["notify_reporter"] == "true"}
                class="checkbox checkbox-sm"
              />
              {gettext("Tell the reporter")}
            </label>
            <textarea
              name="reporter_message"
              rows="3"
              aria-label={gettext("Tell the reporter")}
              placeholder={gettext("Blank sends the default notice")}
              class="textarea w-full text-sm"
            >{@form.values["reporter_message"]}</textarea>
          </div>

          <p :if={!@form.reporter_id} class="text-xs text-muted">
            {gettext("Filed without an account: there is nobody to notify.")}
            <a :if={@form.email} href={"mailto:" <> @form.email} class="link">{@form.email}</a>
          </p>

          <p :if={@form.error} class="text-error text-xs">{@form.error}</p>

          <div class="modal-action">
            <button type="button" phx-click="close_action" class="btn btn-sm">
              <.icon name="hero-x-mark-solid" class="size-4" />
              {gettext("Cancel")}
            </button>
            <button type="submit" class="btn btn-primary btn-sm">
              <.icon name={icon_name(@form.action)} class="size-4" />
              {title(@form.action)}
            </button>
          </div>
        </form>
      </div>
    </div>
    """
  end
end
