defmodule Gamend.Reports.Notices do
  @moduledoc """
  The notifications reports send: one standing "N reports waiting" alert per
  admin, a warning to a reported player, and a reply to a reporter who had an
  account. `Gamend.Chat.Moderation.Notices` sends its own through `deliver/4`
  and `alert_admins/2`.

  The notification table
  upserts on `(sender_id, recipient_id, title)` and each notice is sent with
  the recipient as its own sender, so an admin keeps one alert whose count
  moves rather than one per report, and a reporter one "reviewed" entry.
  """

  require Logger

  alias Gamend.Accounts
  alias Gamend.Notifications

  require Gamend.Reports.ReportStatus, as: ReportStatus
  require Gamend.Notifications.NotificationType, as: NotificationType

  @admin_title "New reports"
  @reporter_title "Your report was reviewed"
  @warning_title "Warning from the moderators"

  @doc "Title of the admin alert (constant, so alerts collapse into one)."
  @spec admin_title() :: String.t()
  def admin_title, do: @admin_title

  @doc "Title of the reply a reporter receives."
  @spec reporter_title() :: String.t()
  def reporter_title, do: @reporter_title

  @doc """
  Tell every admin how many reports are open, with a link to the queue
  (`"url"`, which `/notifications` and a push open). Nothing is sent at zero:
  an emptied queue leaves the last alert as it was, read or not.
  """
  @spec notify_admins(non_neg_integer()) :: :ok
  def notify_admins(open_count) do
    alert_admins(open_count, %{
      title: @admin_title,
      noun: "report",
      type: NotificationType.report(),
      url: "/admin/reports"
    })
  end

  @doc """
  Tell every admin that `open_count` of a queue's reports wait, under its
  `title`; `noun` is what the queue holds, in the singular.
  """
  @spec alert_admins(non_neg_integer(), %{
          title: String.t(),
          noun: String.t(),
          type: String.t(),
          url: String.t()
        }) :: :ok
  def alert_admins(0, _queue), do: :ok

  def alert_admins(open_count, queue) when is_integer(open_count) do
    content =
      case open_count do
        1 -> "1 #{queue.noun} is waiting for review."
        n -> "#{n} #{queue.noun}s are waiting for review."
      end

    Enum.each(Accounts.list_admin_ids(), fn admin_id ->
      deliver(admin_id, queue.title, content, %{
        "type" => queue.type,
        "open_reports" => open_count,
        "url" => queue.url
      })
    end)
  end

  @doc """
  Send `message` to the player who filed a report, under `title` (core's
  "Your report was reviewed", or the kind's: `Gamend.Reports.reply_title/1`).
  """
  @spec notify_reporter(Ecto.UUID.t(), String.t(), String.t()) :: :ok
  def notify_reporter(user_id, message, title \\ @reporter_title),
    do: deliver(user_id, title, message, %{"type" => "report_resolved"})

  @doc "Title of the warning a reported player receives."
  @spec warning_title() :: String.t()
  def warning_title, do: @warning_title

  @doc "Warn a reported player, from either queue."
  @spec warn_player(Ecto.UUID.t(), String.t()) :: :ok
  def warn_player(user_id, message),
    do: deliver(user_id, @warning_title, message, %{"type" => "chat_warning"})

  @doc "A starting point for the warning. It never says who reported them."
  @spec default_warning_message() :: String.t()
  def default_warning_message do
    "Your account was reported and reviewed by a moderator. " <>
      "Please play fair: repeated reports can lead to a ban."
  end

  @doc """
  A starting point for the reply, by the status the report was closed with.
  A fixed one ends on what the host pays for it (`Gamend.Reports.reward_text/1`).
  """
  @spec default_reporter_message(String.t(), String.t() | nil) :: String.t()
  def default_reporter_message(status, about \\ nil)

  def default_reporter_message(ReportStatus.fixed(), about) do
    fixed = "Thanks for your report#{about(about)}. It is fixed now."

    case Gamend.Reports.reward_text(:paid) do
      nil -> fixed
      paid -> fixed <> " " <> paid
    end
  end

  def default_reporter_message(ReportStatus.duplicate(), about),
    do: "Thanks for your report#{about(about)}. Someone reported it before you, and we are on it."

  def default_reporter_message(ReportStatus.actioned(), about),
    do: "Thanks for your report#{about(about)}. A moderator reviewed it and took action."

  def default_reporter_message(ReportStatus.dismissed(), about),
    do:
      "Thanks for your report#{about(about)}. A moderator reviewed it and decided no action was needed."

  def default_reporter_message(_status, about),
    do: "Thanks for your report#{about(about)}. We looked at it and are leaving it as it is."

  defp about(nil), do: ""
  defp about(""), do: ""
  defp about(text), do: " about \"#{text}\""

  @doc """
  Send one notice, the recipient as its own sender (see the module doc).
  Best-effort, but never silent: an undelivered notice is a bug (an
  unregistered `metadata["type"]` is rejected at write time), so it is logged.
  """
  @spec deliver(Ecto.UUID.t(), String.t(), String.t(), map()) :: :ok
  def deliver(user_id, title, content, metadata) when is_binary(user_id) do
    case Notifications.admin_create_notification(user_id, user_id, %{
           "title" => title,
           "content" => content,
           "metadata" => metadata
         }) do
      {:ok, _notification} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "report notice #{inspect(title)} not delivered to #{user_id}: #{inspect(reason)}"
        )

        :ok
    end
  rescue
    error ->
      Logger.warning("report notice failed: " <> Exception.message(error))
      :ok
  catch
    :exit, _reason -> :ok
  end

  def deliver(_user_id, _title, _content, _metadata), do: :ok
end
