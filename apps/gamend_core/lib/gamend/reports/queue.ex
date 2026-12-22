defmodule Gamend.Reports.Queue do
  @moduledoc """
  What the two report queues do alike: closing a report once however many
  moderators press at the same time, and counting them.

  `Gamend.Reports` (pages, words, players) and `Gamend.Chat.Reports` (chat
  messages) keep their own tables, statuses and hooks. Both rows have
  `status`, `resolution_note`, `resolved_by` and `resolved_at`, and a
  `resolve_changeset/2`, which is all this needs.
  """

  import Ecto.Query

  alias Gamend.Repo

  require Gamend.Chat.ChatReportStatus, as: ChatReportStatus
  require Gamend.Reports.ReportStatus, as: ReportStatus

  @fields [:status, :resolution_note, :resolved_by, :resolved_at]
  @unresolved [ReportStatus.open(), ChatReportStatus.reviewing()]

  @doc """
  Move `report` to `status`, one of `allowed`, noting who closed it and when
  (`"note"` and `"resolved_by"` in `attrs`, string keys). Back to an
  unresolved status, those are cleared.

  Written only while the report still has the status `report` holds, else
  `{:error, :status_changed}`. What a close sends (a hook, a message to the
  reporter) follows from that status, and deciding it from the caller's struct
  let two moderators closing one open report both see it open: both writes
  landed and everything was sent twice. Now the second writes nothing.
  """
  @spec move(struct(), String.t(), map(), [String.t()]) ::
          {:ok, struct()} | {:error, Ecto.Changeset.t() | :status_changed}
  def move(%schema{id: id, status: seen} = report, status, attrs, allowed) do
    changeset =
      report
      |> schema.resolve_changeset(changes(status, attrs))
      |> Ecto.Changeset.validate_inclusion(:status, allowed)

    with {:ok, _valid} <- Ecto.Changeset.apply_action(changeset, :update) do
      set = Enum.map(@fields, &{&1, Ecto.Changeset.get_field(changeset, &1)})

      from(r in schema, where: r.id == ^id and r.status == ^seen)
      |> Repo.compare_and_set(set: [{:updated_at, DateTime.utc_now(:second)} | set])
      |> case do
        {:ok, moved} -> {:ok, moved}
        {:error, :precondition_failed} -> {:error, :status_changed}
      end
    end
  end

  defp changes(status, _attrs) when status in @unresolved,
    do: %{
      "status" => status,
      "resolution_note" => nil,
      "resolved_by" => nil,
      "resolved_at" => nil
    }

  defp changes(status, attrs),
    do: %{
      "status" => status,
      "resolution_note" => text(attrs["note"]),
      "resolved_by" => attrs["resolved_by"],
      "resolved_at" => DateTime.utc_now(:second)
    }

  @doc "The reply for the reporter in `attrs` (`\"message\"`), nil when there is nothing to send."
  @spec reply(map()) :: String.t() | nil
  def reply(attrs), do: text(attrs["message"])

  @doc "Reports per status, as `%{status => count}`."
  @spec count_by_status(module()) :: %{String.t() => non_neg_integer()}
  def count_by_status(schema) do
    from(r in schema, group_by: r.status, select: {r.status, count(r.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "How many of `query`'s reports were filed in the last 24 hours. Counted on rows, so it holds across restarts and instances."
  @spec count_today(Ecto.Queryable.t()) :: non_neg_integer()
  def count_today(query) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -24, :hour)
    from(r in query, where: r.inserted_at > ^cutoff) |> Repo.aggregate(:count, :id)
  end

  @doc "Whether `count` has reached `limit`; 0 or nil is no limit."
  @spec over?(integer() | nil, non_neg_integer()) :: boolean()
  def over?(limit, count) when is_integer(limit) and limit > 0, do: count >= limit
  def over?(_limit, _count), do: false

  defp text(value) when is_binary(value), do: Gamend.Parse.blank_to_nil(String.trim(value))
  defp text(_value), do: nil
end
