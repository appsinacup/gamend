defmodule GamendWeb.Api.V1.MatchmakingController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Gamend.Accounts.Scope
  alias Gamend.Matchmaking
  alias GamendWeb.Schemas

  alias GamendWeb.Schemas.{
    CancelledCountResponse,
    MatchmakingStatsResponse,
    MatchmakingTicketResponse
  }

  alias OpenApiSpex.Schema

  tags(["Matchmaking"])

  @ticket_request_schema %Schema{
    type: :object,
    properties: %{
      match_params: %Schema{
        type: :object,
        description: "Key/value pairs; only identical params match together",
        additionalProperties: %Schema{
          oneOf: [%Schema{type: :string}, %Schema{type: :number}, %Schema{type: :boolean}]
        }
      },
      min_players: %Schema{type: :integer},
      max_players: %Schema{type: :integer}
    }
  }

  operation(:create,
    operation_id: "matchmaking_join",
    summary: "Join the matchmaking queue",
    description: """
    Creates a matchmaking ticket for the caller. Tickets with identical
    match_params are grouped; when enough are queued the server creates a
    hidden lobby and pushes a `match_found` event on the caller's user
    channel; `ticket_queued` and `ticket_cancelled` tell where the ticket
    stands. A game's server hook may ask everyone to accept a formed match
    first (the `ready_check_*` events, answered at `POST /me/ready_check`), or
    seat it in a lobby of its choice. A lobby's host
    who queues fills that lobby (backfill: the ticket's `lobby_id`). Keep a
    socket connected while queued — a player who stays offline past the grace
    period is dropped from the queue by the sweep.

    A caller in a party queues the whole party: one ticket per member, matched
    as an indivisible unit. Refusals: `already_queued` (409) when the caller or
    any member is already in the queue; `not_party_leader` (403) when a member
    rather than the leader calls this; `party_has_blocked_pair` (403) when two
    members have blocked each other; `party_too_large` (400) when the party
    cannot fit in `max_players`; `account_required` (403) for a guest where
    the server requires an account to queue.
    """,
    security: [%{"authorization" => []}],
    request_body: {"Ticket", "application/json", @ticket_request_schema},
    responses: [
      created: {"Ticket", "application/json", MatchmakingTicketResponse},
      bad_request: Schemas.error("The party cannot fit in max_players"),
      forbidden:
        Schemas.error("Not the party leader, two members blocked each other, or a guest"),
      conflict: Schemas.error("Already queued"),
      unauthorized: Schemas.error("Not authenticated"),
      unprocessable_entity: Schemas.error("Validation failed")
    ]
  )

  def create(conn, params) do
    user = Scope.user(conn.assigns.current_scope)

    case Matchmaking.join(
           user,
           Map.get(params, "match_params", %{}),
           parse_optional_int(params["min_players"]),
           parse_optional_int(params["max_players"])
         ) do
      {:ok, ticket} ->
        reply_data(conn, :created, serialize(ticket))

      {:error, reason} when is_atom(reason) ->
        reply_error(conn, join_status(reason), reason)

      {:error, changeset} ->
        unprocessable(conn, changeset)
    end
  end

  operation(:replace,
    operation_id: "replace_matchmaking_ticket",
    summary: "Replace a queued matchmaking ticket",
    description:
      "Change a solo or party search atomically. The replacement starts at the back of the queue.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Caller ticket ID to replace",
        required: true
      ]
    ],
    request_body: {"Replacement ticket", "application/json", @ticket_request_schema},
    responses: [
      created: {"Replacement ticket", "application/json", MatchmakingTicketResponse},
      not_found: Schemas.error("Ticket not found"),
      bad_request: Schemas.error("The party cannot fit in max_players"),
      forbidden: Schemas.error("Party or account rules or a game hook refused"),
      conflict:
        Schemas.error("Ticket was already claimed, cancelled or replaced, or the party changed"),
      unauthorized: Schemas.error("Not authenticated"),
      unprocessable_entity: Schemas.error("Validation failed")
    ]
  )

  def replace(conn, %{"id" => id}) do
    user = Scope.user(conn.assigns.current_scope)
    params = conn.body_params

    case Matchmaking.replace_ticket(
           user,
           id,
           Map.get(params, "match_params", %{}),
           parse_optional_int(Map.get(params, "min_players")),
           parse_optional_int(Map.get(params, "max_players"))
         ) do
      {:ok, ticket} -> reply_data(conn, :created, serialize(ticket))
      {:error, %Ecto.Changeset{} = changeset} -> unprocessable(conn, changeset)
      {:error, reason} -> reply_reason(conn, reason)
    end
  end

  operation(:delete,
    operation_id: "matchmaking_cancel",
    summary: "Leave the matchmaking queue",
    description: "Cancels all of the caller's queued tickets.",
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Tickets cancelled", "application/json", CancelledCountResponse},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def delete(conn, _params) do
    cancelled = Matchmaking.cancel(conn.assigns.current_scope.user_id)
    reply_data(conn, %{cancelled: cancelled})
  end

  operation(:me,
    operation_id: "matchmaking_my_ticket",
    summary: "Get my current ticket",
    description: "The caller's queued ticket; 404 `not_queued` when not in the queue.",
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Ticket", "application/json", MatchmakingTicketResponse},
      not_found: Schemas.error("Not in the queue"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def me(conn, _params) do
    case Matchmaking.current_ticket(conn.assigns.current_scope.user_id) do
      nil -> reply_error(conn, :not_found, "not_queued")
      ticket -> reply_data(conn, serialize(ticket))
    end
  end

  operation(:stats,
    operation_id: "matchmaking_stats",
    summary: "Queue statistics",
    description: "Waiting-player depth per match_params group. Public.",
    responses: [ok: {"Stats", "application/json", MatchmakingStatsResponse}]
  )

  def stats(conn, _params) do
    stats = Matchmaking.stats()
    # Public view: queue depths only, not lifetime matched/cancelled counters.
    reply_data(conn, %{queued: stats.queued, queues: stats.queues})
  end

  # ── helpers ───────────────────────────────────────────────────────────────

  defp serialize(ticket) do
    %{
      id: ticket.id,
      status: ticket.status,
      match_params: ticket.match_params || %{},
      min_players: ticket.min_players,
      max_players: ticket.max_players,
      timeout_ms: ticket.timeout_ms,
      lobby_id: ticket.lobby_id || "",
      queued_at: ticket.queued_at,
      matched_at: ticket.matched_at,
      match_id: ticket.match_id || ""
    }
  end

  # Already in the queue is a state that holds (409); the party rules are
  # refusals (403); a party bigger than the requested match is a request that
  # cannot be met as asked (400).
  defp join_status(:already_queued), do: :conflict
  defp join_status(:party_too_large), do: :bad_request
  defp join_status(_refusal), do: :forbidden

  defp parse_optional_int(value) when is_integer(value), do: value

  defp parse_optional_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, _} -> int
      :error -> nil
    end
  end

  defp parse_optional_int(_value), do: nil
end
