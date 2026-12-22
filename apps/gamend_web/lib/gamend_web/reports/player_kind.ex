defmodule GamendWeb.Reports.PlayerKind do
  @moduledoc """
  How core's `"player"` report kind (`Gamend.Reports.Kinds.Player`) looks in
  the admin queue: the names the account had when it was reported, a link to
  the account, and one to every report about it, whatever their topic.
  """
  use GamendWeb, :html

  alias Gamend.Reports
  alias Gamend.Reports.Kinds.Player

  require Gamend.Reports.PlayerTopic, as: PlayerTopic

  @behaviour GamendWeb.Reports.KindUI

  @impl true
  def label, do: gettext("A player")

  @impl true
  def description, do: gettext("Cheating, griefing or a bad name")

  @impl true
  def icon, do: "hero-user-solid"

  @impl true
  def topic_label(PlayerTopic.cheating()), do: gettext("Cheating")
  def topic_label(PlayerTopic.exploiting()), do: gettext("Exploiting a bug")
  def topic_label(PlayerTopic.griefing()), do: gettext("Griefing")
  def topic_label(PlayerTopic.offensive_name()), do: gettext("Offensive name")
  def topic_label(_other), do: gettext("Something else")

  @impl true
  def subject_label(%{subject: subject}), do: name(subject)

  @impl true
  def admin_subject(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-x-3 gap-y-1">
      <.link navigate={~p"/admin/users?q=#{Reports.player_id(@report)}"} class="link font-semibold">
        {name(@report.subject) || Reports.player_id(@report)}
      </.link>
      <span :if={other_name(@report.subject)} class="text-sm">
        {other_name(@report.subject)}
      </span>
      <span class="font-mono text-xs text-muted">{Reports.player_id(@report)}</span>
      <.link patch={reports_path(Reports.player_id(@report))} class="link text-sm">
        {gettext("All reports about them")}
      </.link>
      <.link
        navigate={~p"/admin/chat/reports?reported_user_id=#{Reports.player_id(@report)}"}
        class="link text-sm"
      >
        {gettext("Chat reports")}
      </.link>
    </div>
    """
  end

  @doc "The queue filtered to every report about `player_id`, closed ones too."
  @spec reports_path(String.t()) :: String.t()
  def reports_path(player_id),
    do:
      ~p"/admin/reports?#{%{"kind" => Player.key(), "status" => "", "subject-ref" => player_id}}"

  defp name(subject), do: present(subject["username"]) || present(subject["display_name"])

  # The display name beside the username, when it says something else.
  defp other_name(subject) do
    display_name = present(subject["display_name"])
    if display_name != name(subject), do: display_name
  end

  defp present(value) when is_binary(value) and value != "", do: value
  defp present(_value), do: nil
end
