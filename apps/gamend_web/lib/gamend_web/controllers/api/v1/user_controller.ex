defmodule GamendWeb.Api.V1.UserController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  import GamendWeb.Helpers.ParamParser

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias Gamend.Friends
  alias GamendWeb.Pagination
  alias GamendWeb.Schemas
  alias GamendWeb.Schemas.{PlayerStatsResponse, PublicUserPage, PublicUserResponse}
  alias GamendWeb.Serializers
  alias OpenApiSpex.Schema

  require Gamend.Friends.Standing, as: Standing

  tags(["Users"])

  operation(:index,
    operation_id: "search_users",
    security: [%{}, %{"authorization" => []}],
    summary: "Search users by id, username, or display_name",
    description:
      "Public. The players whose username or display name starts with `q`, or whose id it is, best match first: that id, that exact username, that exact display name, then the rest by username. For one player whose username you know, call `get_user_by_username`. `profile_url` is empty without a token, and presence is always blank: friends and members of a shared lobby, party or group get it from those endpoints and their channels.",
    parameters: [
      q: [in: :query, schema: %Schema{type: :string}],
      page: [in: :query, schema: %Schema{type: :integer}],
      page_size: [in: :query, schema: %Schema{type: :integer}]
    ],
    responses: [
      ok: {"Users (paginated)", "application/json", PublicUserPage}
    ]
  )

  operation(:show,
    operation_id: "get_user",
    security: [%{}, %{"authorization" => []}],
    summary: "Get a user by id",
    description:
      "Public. `profile_url` is empty without a token, and presence is always blank, as in `GET /users`. `friendship` says what the player is to the caller.",
    parameters: [id: [in: :path, schema: %Schema{type: :string, format: :uuid}, required: true]],
    responses: [
      ok: {"User", "application/json", PublicUserResponse},
      bad_request: Schemas.error("Malformed id"),
      not_found: Schemas.error("Not found")
    ]
  )

  operation(:show_by_username,
    operation_id: "get_user_by_username",
    security: [%{}, %{"authorization" => []}],
    summary: "Get a user by username",
    description:
      "The player with exactly this username, in any letter case. Answers as `GET /users/:id` does.",
    parameters: [username: [in: :path, schema: %Schema{type: :string}, required: true]],
    responses: [
      ok: {"User", "application/json", PublicUserResponse},
      not_found: Schemas.error("No player has this username")
    ]
  )

  operation(:stats,
    operation_id: "user_stats",
    summary: "Player counts",
    description:
      "Aggregate player counts. Public, and cached — treat the numbers as up to a minute old.",
    responses: [
      ok: {"Player stats", "application/json", PlayerStatsResponse}
    ]
  )

  def stats(conn, _params), do: reply_data(conn, Accounts.player_stats())

  def index(conn, params) do
    q = Map.get(params, "q", "")
    {page, page_size} = Pagination.params(params)

    users = if q == "", do: [], else: Accounts.search_users(q, page: page, page_size: page_size)

    reader = Scope.user(conn.assigns[:current_scope])

    standings = Friends.standings(reader && reader.id, Enum.map(users, & &1.id))

    serialized =
      Serializers.in_reader_locale(reader, fn ->
        Enum.map(users, &serialize_user(&1, reader, standings))
      end)

    total_count = if q == "", do: 0, else: Accounts.count_search_users(q)

    reply_page(conn, serialized, page, page_size, total_count)
  end

  def show(conn, %{"id" => id}) do
    case parse_id(id) do
      nil ->
        reply_error(conn, :bad_request, "invalid_id")

      user_id ->
        reply_user(conn, Accounts.get_user(user_id))
    end
  end

  def show_by_username(conn, %{"username" => username}),
    do: reply_user(conn, Accounts.get_user_by_username(username))

  defp reply_user(conn, nil), do: reply_error(conn, :not_found, "not_found")

  defp reply_user(conn, user) do
    reader = Scope.user(conn.assigns[:current_scope])

    standings = Friends.standings(reader && reader.id, [user.id])

    reply_data(
      conn,
      Serializers.in_reader_locale(reader, fn -> serialize_user(user, reader, standings) end)
    )
  end

  # `serialize_brief/1` is built for party, lobby and friend member lists, where
  # the caller is already in the room with the user. Anyone may call these two
  # endpoints, signed in or not, so a found user is a stranger
  # (`Serializers.stranger_brief/1`): no presence, and no metadata but the keys a
  # host made public with :public_user_metadata_keys. A game keeps position,
  # destination or study state in there, and a name-prefix search handing it out
  # is a stranger tracking a named player.
  #
  # The avatar takes a signed-in caller, as in `GET /groups/:id/members`: it is
  # often a photograph of the account holder, copied from the provider they
  # signed in with, and an open endpoint would hand out the picture and the name
  # together to anyone with a name prefix.
  #
  # No lobby or party id either. A lobby id is enough to join a lobby or walk
  # into a WebRTC signaling room, so "which room is this player in" next to a
  # name search was the discovery half of several other problems. Authenticated
  # callers get membership from the lobby, party and channel APIs, which check
  # the caller's relationship to it.
  #
  # `friendship` is the caller's own tie to the user (`Friends.standings/2`),
  # so it tells them nothing they did not do or agree to: a player who
  # blocked the caller reads as "none".
  defp serialize_user(user, reader, standings) do
    brief = Serializers.stranger_brief(user)
    brief = if reader, do: brief, else: %{brief | profile_url: ""}

    brief
    |> Map.put(:card, Serializers.player_card(user))
    |> Map.put(:friendship, Map.get(standings, user.id, Standing.none()))
  end
end
