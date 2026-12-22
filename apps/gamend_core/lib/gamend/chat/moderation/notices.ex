defmodule Gamend.Chat.Moderation.Notices do
  @moduledoc """
  The notifications chat moderation sends: alerting admins that a report landed,
  telling a player they were muted, and telling a reporter what came of their
  report. They go out through `Gamend.Reports.Notices`, which also has the
  warning to a player and the default reply to a reporter.

  Every message has a `default_*` function so the admin console can prefill the
  box and let a moderator edit it before sending. The text is the moderator's,
  not core's — these are only sensible starting points.

  All of them are sent with the recipient as their own sender: the notification
  table upserts on `(sender_id, recipient_id, title)`, so a
  player who is muted twice keeps one "You have been muted" entry (re-marked
  unread) instead of collecting a pile, and an admin sees one standing "New
  chat reports" alert rather than one per report.
  """

  alias Gamend.Bans.Ban
  alias Gamend.Reports.Notices

  require Gamend.Bans.BanScope, as: BanScope

  @chat "chat"

  @report_title "New chat reports"
  @mute_title "You have been muted"
  @report_resolved_title "Your report was reviewed"

  @doc "Title used for the admin report alert (constant, so alerts collapse)."
  @spec report_title() :: String.t()
  def report_title, do: @report_title

  @doc "Title used for the player mute notice."
  @spec mute_title() :: String.t()
  def mute_title, do: @mute_title

  @doc "Title used when telling a reporter their report was handled."
  @spec report_resolved_title() :: String.t()
  def report_resolved_title, do: @report_resolved_title

  @doc """
  Tell every admin that a report is waiting.

  Best-effort and fire-and-forget: a failure here must never take down the
  report that triggered it.
  """
  @spec notify_admins_of_report(non_neg_integer()) :: :ok
  def notify_admins_of_report(open_count) do
    Notices.alert_admins(open_count, %{
      title: @report_title,
      noun: "chat report",
      type: "chat_report",
      url: "/admin/chat/reports"
    })
  end

  @doc "Default body for the notice a muted player receives."
  @spec default_mute_message(Ban.t()) :: String.t()
  def default_mute_message(%Ban{} = mute) do
    "You can no longer send messages in #{scope_phrase(mute.scope)}#{duration_phrase(mute.expires_at)}." <>
      reason_phrase(mute.reason)
  end

  @doc "Default body for a moderator warning about a reported message."
  @spec default_warning_message(String.t() | nil) :: String.t()
  def default_warning_message(content_snapshot) do
    base =
      "A message you sent was reported and reviewed by a moderator. " <>
        "Please keep chat civil — repeated reports can lead to a mute."

    case blank(content_snapshot) do
      nil -> base
      snippet -> base <> "\n\nReported message: \"#{snippet}\""
    end
  end

  @doc "Send `message` to a muted player."
  @spec notify_muted(Ecto.UUID.t(), String.t()) :: :ok
  def notify_muted(user_id, message),
    do: Notices.deliver(user_id, @mute_title, message, %{"type" => "chat_mute"})

  @doc "Tell a reporter what came of their report."
  @spec notify_reporter(Ecto.UUID.t(), String.t()) :: :ok
  def notify_reporter(user_id, message),
    do:
      Notices.deliver(user_id, @report_resolved_title, message, %{
        "type" => "chat_report_resolved"
      })

  defp scope_phrase(BanScope.global()), do: @chat
  defp scope_phrase(scope), do: "this #{scope}'s chat"

  defp duration_phrase(nil), do: ""

  defp duration_phrase(%DateTime{} = expires_at) do
    " until #{Calendar.strftime(expires_at, "%Y-%m-%d %H:%M UTC")}"
  end

  defp reason_phrase(reason) do
    case blank(reason) do
      nil -> ""
      value -> " Reason: #{value}"
    end
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil

  defp blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank(_value), do: nil
end
