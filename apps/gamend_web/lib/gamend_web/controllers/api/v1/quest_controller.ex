defmodule GamendWeb.Api.V1.QuestController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Gamend.Quests
  alias GamendWeb.ContentText
  alias GamendWeb.Pagination
  alias GamendWeb.RateLimit
  alias GamendWeb.Schemas
  alias GamendWeb.Schemas.{QuestClaimResponse, QuestPage, QuestStatsResponse}
  alias OpenApiSpex.Schema

  require Gamend.Quests.QuestCategory, as: QuestCategory
  require Gamend.Quests.QuestStatus, as: QuestStatus
  require GamendWeb.UrlParam, as: UrlParam

  tags(["Quests"])

  # ---------------------------------------------------------------------------
  # GET /api/v1/me/quests
  # ---------------------------------------------------------------------------

  operation(:me,
    operation_id: "my_quests",
    security: [%{"authorization" => []}],
    summary: "List my quests",
    description:
      "List active quests with the authenticated user's progress for the current " <>
        "reset period and a claimable flag. Hidden quests appear once completed; " <>
        "chain quests appear once their prerequisite is met. Grouped quests " <>
        "collapse to one entry carrying group_size; pass ?group=<key> to list " <>
        "that group's members instead.",
    parameters: [
      category: [in: :query, schema: %Schema{type: :string}, required: false],
      group: [in: :query, schema: %Schema{type: :string}, required: false],
      page: [in: :query, schema: %Schema{type: :integer}, required: false],
      page_size: [in: :query, schema: %Schema{type: :integer}, required: false]
    ],
    responses: [
      ok: {"Quest list", "application/json", QuestPage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def me(conn, params) do
    case conn.assigns[:current_scope] do
      %{user_id: user_id} ->
        {page, page_size} = Pagination.params(params)
        category = category_filter(params)
        group = blank_filter(params, UrlParam.group())
        opts = [page: page, page_size: page_size, category: category, group: group]

        %{entries: entries, total: total_count} = Quests.user_quest_page(user_id, opts)

        rows = Enum.map(entries, &serialize_entry(&1, user_id))
        reply_page(conn, rows, page, page_size, total_count)

      _ ->
        reply_error(conn, :unauthorized, "not_authenticated")
    end
  end

  # ---------------------------------------------------------------------------
  # POST /api/v1/me/quests/:key/claim
  # ---------------------------------------------------------------------------

  operation(:claim,
    operation_id: "claim_quest",
    security: [%{"authorization" => []}],
    summary: "Claim a completed quest",
    description:
      "Claim the rewards of a completed quest for the current reset period. " <>
        "Claiming is exactly-once: a repeated or concurrent claim answers 409 " <>
        "`already_claimed` and never double-pays. A quest not yet completed answers " <>
        "403 `not_completed`; a guest, where the server requires an account to claim, " <>
        "403 `account_required` (the quest stays completed and pays once they " <>
        "register); a `before_quest_claim` hook's veto 403 `rejected`, its " <>
        "reason in `message`.",
    parameters: [
      key: [in: :path, schema: %Schema{type: :string}, required: true]
    ],
    responses: [
      ok: {"Claimed", "application/json", QuestClaimResponse},
      forbidden: Schemas.error("Not completed, a guest that must register, or vetoed by a hook"),
      not_found: Schemas.error("No quest with that key"),
      conflict: Schemas.error("Already claimed"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def claim(conn, %{"key" => key}) do
    case conn.assigns[:current_scope] do
      %{user_id: user_id} ->
        case Quests.claim(user_id, key) do
          {:ok, %{progress: progress, rewards: rewards}} ->
            reply_data(conn, %{
              progress: serialize_progress(progress),
              rewards: Enum.map(rewards, &serialize_reward/1)
            })

          {:error, :quest_not_found} ->
            reply_error(conn, :not_found, "not_found")

          {:error, :not_completed} ->
            reply_error(conn, :forbidden, "not_completed")

          {:error, :account_required} ->
            reply_error(conn, :forbidden, "account_required")

          {:error, :already_claimed} ->
            reply_error(conn, :conflict, "already_claimed")

          # Anything else is the `before_quest_claim` hook's veto, in its words.
          {:error, reason} ->
            message = if is_binary(reason), do: reason, else: inspect(reason)
            reply_error(conn, :forbidden, "rejected", message)
        end

      _ ->
        reply_error(conn, :unauthorized, "not_authenticated")
    end
  end

  # ---------------------------------------------------------------------------
  # POST /api/v1/me/quests/redeem
  # ---------------------------------------------------------------------------

  operation(:redeem,
    operation_id: "redeem_quest_code",
    security: [%{"authorization" => []}],
    summary: "Redeem a code",
    description:
      "Finishes the code's quest for the caller and pays it at once. Spaces, dashes, " <>
        "letter case and full-width characters in `token` do not matter. The token " <>
        "goes in the body, never a path or query. An unknown, expired, revoked or " <>
        "used-up code answers 404 `code_not_found`, one answer for every miss; a " <>
        "quest the caller already has 409 `already_redeemed`; a guest, where the " <>
        "server requires an account to claim, 403 `account_required`; a " <>
        "`before_quest_claim` hook's veto 403 `rejected`, its reason in `message`, " <>
        "and the code is not spent.",
    request_body:
      {"The code", "application/json",
       %Schema{
         type: :object,
         properties: %{token: %Schema{type: :string, description: "What the player typed"}},
         required: [:token]
       }},
    responses: [
      ok: {"Redeemed", "application/json", QuestClaimResponse},
      bad_request: Schemas.error("token is required (missing_param)"),
      forbidden: Schemas.error("A guest that must register, or vetoed by a hook"),
      not_found: Schemas.error("Not a code that works (code_not_found)"),
      conflict: Schemas.error("The caller already has this quest (already_redeemed)"),
      too_many_requests: Schemas.error("Too many tries (redeem_rate_limit)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def redeem(conn, %{"token" => token}) when is_binary(token) do
    case conn.assigns[:current_scope] do
      %{user_id: user_id} ->
        with :ok <- RateLimit.check_redeem(user_id),
             {:ok, %{progress: progress, rewards: rewards}} <-
               Quests.redeem_code(user_id, token) do
          reply_data(conn, %{
            progress: serialize_progress(progress),
            rewards: Enum.map(rewards, &serialize_reward/1)
          })
        else
          {:error, reason} -> reply_reason(conn, reason)
        end

      _ ->
        reply_error(conn, :unauthorized, "not_authenticated")
    end
  end

  def redeem(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "token is required")
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/quests/redeemable
  # ---------------------------------------------------------------------------

  operation(:redeemable,
    operation_id: "list_redeemable_quests",
    security: [%{}, %{"authorization" => []}],
    summary: "List quests a code can finish",
    description:
      "The open code-only quests, what a redeem screen lists, each with the caller's " <>
        "progress when they have redeemed it. A hidden quest stays off the list until " <>
        "redeemed. Pass ?quest=<key> for just that one.",
    parameters: [
      quest: [in: :query, schema: %Schema{type: :string}, required: false],
      page: [in: :query, schema: %Schema{type: :integer}, required: false],
      page_size: [in: :query, schema: %Schema{type: :integer}, required: false]
    ],
    responses: [ok: {"Quest list", "application/json", QuestPage}]
  )

  def redeemable(conn, params) do
    {page, page_size} = Pagination.params(params)

    user_id =
      case conn.assigns[:current_scope] do
        %{user_id: user_id} -> user_id
        _ -> nil
      end

    %{entries: entries, total: total_count} =
      Quests.redeemable(user_id,
        quest: blank_filter(params, UrlParam.quest()),
        page: page,
        page_size: page_size
      )

    reply_page(
      conn,
      Enum.map(entries, &serialize_entry(&1, user_id)),
      page,
      page_size,
      total_count
    )
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/quests (catalog, gated)
  # ---------------------------------------------------------------------------

  operation(:index,
    operation_id: "list_quests",
    security: [%{}, %{"authorization" => []}],
    summary: "List quests",
    description:
      "Public quest catalog: active, in-window quest definitions. If authenticated, " <>
        "includes user progress (same shape as /me/quests).",
    parameters: [
      category: [in: :query, schema: %Schema{type: :string}, required: false],
      page: [in: :query, schema: %Schema{type: :integer}, required: false],
      page_size: [in: :query, schema: %Schema{type: :integer}, required: false]
    ],
    responses: [ok: {"Quest list", "application/json", QuestPage}]
  )

  operation(:stats,
    operation_id: "quest_stats",
    summary: "Quest progress counts",
    description:
      "Aggregate quest progress. Public, and cached — treat the numbers as up to a minute old.",
    responses: [ok: {"Quest stats", "application/json", QuestStatsResponse}]
  )

  def stats(conn, _params), do: reply_data(conn, Quests.stats())

  def index(conn, params) do
    case conn.assigns[:current_scope] do
      %{user_id: _} ->
        me(conn, params)

      _ ->
        {page, page_size} = Pagination.params(params)
        now = DateTime.utc_now(:second)

        category = category_filter(params)

        visible =
          Quests.catalog()
          |> Enum.filter(fn q ->
            within_window?(q, now) and category in [nil, q.category]
          end)
          |> Quests.host_visible(nil)

        entries =
          visible
          |> Enum.drop((page - 1) * page_size)
          |> Enum.take(page_size)
          |> Enum.map(fn quest -> %{quest: quest, progress: nil, claimable: false} end)

        rows = Enum.map(entries, &serialize_entry(&1, nil))
        reply_page(conn, rows, page, page_size, length(visible))
    end
  end

  # `?category=` decodes to "" rather than nil, and "" is nobody's category, so
  # the filter dropped every quest — a client asking for ALL categories got an
  # empty list back. Blank means no filter, the same as leaving the param off.
  defp category_filter(params), do: blank_filter(params, UrlParam.category())

  defp blank_filter(params, name) do
    case params[name] do
      value when is_binary(value) ->
        trimmed = String.trim(value)
        if trimmed == "", do: nil, else: trimmed

      _ ->
        nil
    end
  end

  defp within_window?(quest, now) do
    (is_nil(quest.starts_at) or DateTime.compare(quest.starts_at, now) != :gt) and
      (is_nil(quest.ends_at) or DateTime.compare(quest.ends_at, now) == :gt)
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/quests/user/:user_id (public completions, gated)
  # ---------------------------------------------------------------------------

  operation(:user_quests,
    operation_id: "user_quests",
    security: [%{}, %{"authorization" => []}],
    summary: "List a user's completed quests",
    description:
      "Publicly visible completions for a specific user, newest first — " <>
        "defaults to category \"achievement\". Hidden quests appear once earned.",
    parameters: [
      user_id: [in: :path, schema: %Schema{type: :string, format: :uuid}, required: true],
      category: [in: :query, schema: %Schema{type: :string}, required: false],
      page: [in: :query, schema: %Schema{type: :integer}, required: false],
      page_size: [in: :query, schema: %Schema{type: :integer}, required: false]
    ],
    responses: [
      ok: {"Completed quests", "application/json", QuestPage},
      bad_request: Schemas.error("`user_id` is not a UUID (invalid_id)")
    ]
  )

  def user_quests(conn, %{"user_id" => user_id_str} = params) do
    case Ecto.UUID.cast(user_id_str) do
      {:ok, user_id} ->
        {page, page_size} = Pagination.params(params)
        category = category_filter(params) || QuestCategory.achievement()
        opts = [page: page, page_size: page_size, category: category]

        entries = Quests.list_user_completions(user_id, opts)
        total_count = Quests.count_user_completions(user_id, category: category)

        reader = viewer_id(conn)

        rows =
          Enum.map(entries, fn %{quest: quest, progress: progress} ->
            serialize_entry(%{quest: quest, progress: progress, claimable: false}, reader)
          end)

        reply_page(conn, rows, page, page_size, total_count)

      _ ->
        reply_error(conn, :bad_request, "invalid_id")
    end
  end

  # ---------------------------------------------------------------------------
  # Serialization
  # ---------------------------------------------------------------------------

  # In the caller's language, as the quests page shows it (`ContentText`):
  # translated before the counter is collapsed, since the msgid holds `%{n}`.
  @doc """
  One of `Gamend.Quests.user_quest_page/2`'s entries as this API lists it to
  `reader`: the quest in the caller's language, its progress, its group and
  what the host says of it (`action`, `note`, `lock`). `GamendWeb.QuestsRow`
  lists the same.
  """
  @spec serialize_entry(map(), String.t() | nil) :: map()
  def serialize_entry(%{quest: quest} = entry, reader) do
    %{entry | quest: ContentText.translate(quest)}
    |> serialize_quest()
    |> Map.put(:group_key, quest.group_key || "")
    |> Map.put(:group_title, quest.group_title || "")
    |> Map.put(:group_size, Map.get(entry, :group_size, 1))
    |> Map.merge(host_fields(entry, reader))
  end

  # What the host says of this quest to the reader asking, as the quests page
  # draws it (`GamendWeb.QuestsLive`): where it is done (`action`, the card's
  # button and link, `Quests.host_action/2`), a line under its description
  # (`note`, `Quests.host_note/2`) and why it cannot be claimed yet (`lock`,
  # `Quests.host_lock_label/2`). A client draws the same card from them. A
  # note or a lock is about an account: a visitor gets neither, and a hidden
  # quest not yet earned no note.
  defp host_fields(%{quest: quest, progress: progress}, reader) do
    secret? = quest.hidden and not done?(progress)

    %{
      action: action_json(Quests.host_action(quest, reader)),
      note: if(reader && !secret?, do: note_json(Quests.host_note(quest, reader))),
      lock: (reader && Quests.host_lock_label(quest, reader)) || ""
    }
  end

  # A thing has a title on the API (its rule R16): the host's items are
  # named, and a flag left out is empty.
  defp note_json(%{label: label, items: items}) do
    %{
      label: label,
      items: Enum.map(items, &%{title: &1.name, flag: Map.get(&1, :flag) || ""})
    }
  end

  defp note_json(_note), do: nil

  defp action_json({label, path}), do: %{label: label, path: path}
  defp action_json(_action), do: nil

  defp done?(nil), do: false
  defp done?(progress), do: progress.status in [QuestStatus.completed(), QuestStatus.claimed()]

  defp viewer_id(conn) do
    case conn.assigns[:current_scope] do
      %{user_id: user_id} -> user_id
      _ -> nil
    end
  end

  defp serialize_quest(%{quest: quest, progress: progress, claimable: claimable}) do
    completed? =
      progress != nil and progress.status in [QuestStatus.completed(), QuestStatus.claimed()]

    # The API ships the stored string, so a repeat quest's `%{n}` has to be
    # collapsed here. The web pages leave it in place until Gettext fills it,
    # which is why `resolve_counter/2` does not do this for everyone.
    quest = Quests.render_counter(quest)

    base =
      if quest.hidden and not completed? do
        # Hidden + not completed: obscure all details
        %{
          id: quest.id,
          key: quest.key,
          title: "???",
          description: "???",
          icon_url: "",
          sort_order: quest.sort_order,
          hidden: true,
          reset: quest.reset,
          reset_interval_days: quest.reset_interval_days,
          category: quest.category || "",
          objectives: [],
          rewards: [],
          auto_claim: quest.auto_claim,
          code_only: quest.code_only,
          prerequisite_quest_key: quest.prerequisite_quest_key || "",
          starts_at: quest.starts_at,
          ends_at: quest.ends_at,
          metadata: %{}
        }
      else
        %{
          id: quest.id,
          key: quest.key,
          title: quest.title,
          description: quest.description || "",
          icon_url: quest.icon_url || "",
          sort_order: quest.sort_order,
          hidden: quest.hidden,
          reset: quest.reset,
          reset_interval_days: quest.reset_interval_days,
          category: quest.category || "",
          objectives: Enum.map(quest.objectives, &serialize_objective/1),
          rewards: Enum.map(quest.rewards, &serialize_reward/1),
          auto_claim: quest.auto_claim,
          code_only: quest.code_only,
          prerequisite_quest_key: quest.prerequisite_quest_key || "",
          starts_at: quest.starts_at,
          ends_at: quest.ends_at,
          metadata: quest.metadata || %{}
        }
      end

    Map.merge(base, %{progress: serialize_progress(progress), claimable: claimable})
  end

  defp serialize_objective(objective) do
    %{event: objective.event, target: objective.target, params: objective.params || %{}}
  end

  defp serialize_reward(reward) do
    %{type: reward.type, code: reward.code, amount: reward.amount}
  end

  defp serialize_progress(nil), do: nil

  defp serialize_progress(progress) do
    %{
      period_key: progress.period_key || "",
      objective_progress: progress.objective_progress || %{},
      status: progress.status,
      completed_at: progress.completed_at,
      claimed_at: progress.claimed_at,
      claim_count: progress.claim_count
    }
  end
end
