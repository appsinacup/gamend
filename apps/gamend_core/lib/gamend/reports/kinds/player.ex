defmodule Gamend.Reports.Kinds.Player do
  @moduledoc """
  The built-in report kind about another player's account: cheating, an
  exploit, griefing, a name. What is wrong need not have been said in chat;
  a message is reported with `Gamend.Chat.Reports` instead.

  The subject is `%{"id" => user_id}`. The snapshot keeps the names the
  account had when it was reported, since a reported name is often changed
  before anyone reads the report. The duplicates key is the account's id
  alone, which `Gamend.Reports` relies on (`Gamend.Reports.player_id/1`): a
  host's own kind with this key keeps it so.

  Filed from the API and the host's code, not from `/report`: a player is
  reported from where they are met (a match, a board), never looked up.

  It closes as `actioned` or `dismissed`, never `fixed`, so what a host pays
  for a fixed report is not paid for reporting players.
  """

  alias Gamend.Accounts
  alias Gamend.Accounts.User

  require Gamend.Reports.PlayerTopic, as: PlayerTopic
  require Gamend.Reports.ReportSource, as: ReportSource
  require Gamend.Reports.ReportStatus, as: ReportStatus

  @behaviour Gamend.Reports.Kind

  @impl true
  def key, do: "player"

  @impl true
  def topics, do: PlayerTopic.all()

  @impl true
  def max_attachments, do: 3

  @impl true
  def description_required?(topic), do: topic == PlayerTopic.other()

  @impl true
  def ui, do: GamendWeb.Reports.PlayerKind

  @impl true
  def sources, do: [ReportSource.api(), ReportSource.host()]

  @impl true
  def closing, do: [ReportStatus.actioned(), ReportStatus.dismissed()]

  @impl true
  def cast(params, context) do
    reporter_id = context[:user_id]

    case player(get_in(params, ["subject", "id"])) do
      nil ->
        {:error, :player_not_found}

      %User{id: ^reporter_id} ->
        {:error, :own_account}

      %User{} = user ->
        subject = %{
          "id" => user.id,
          "username" => user.username,
          "display_name" => user.display_name
        }

        {:ok, %{subject_ref: user.id, subject: subject, data: %{}}}
    end
  end

  defp player(id) when is_binary(id) do
    case Gamend.UUIDv7.cast_or_nil(id) do
      nil -> nil
      id -> Accounts.get_user(id)
    end
  end

  defp player(_id), do: nil
end
