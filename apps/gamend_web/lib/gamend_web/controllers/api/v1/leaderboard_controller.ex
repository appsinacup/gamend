defmodule GamendWeb.Api.V1.LeaderboardController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Gamend.Accounts.User
  alias Gamend.Friends
  alias Gamend.Leaderboards
  alias Gamend.Leaderboards.Leaderboard
  alias GamendWeb.ContentText
  alias GamendWeb.Pagination
  alias GamendWeb.Schemas

  alias GamendWeb.Schemas.{
    LeaderboardKeysResponse,
    LeaderboardPage,
    LeaderboardRecordPage,
    LeaderboardRecordResponse,
    LeaderboardResponse,
    LeaderboardsBySlugResponse
  }

  alias GamendWeb.Serializers
  alias OpenApiSpex.Schema

  require GamendWeb.OpenApiFormat, as: OpenApiFormat
  require Gamend.SortKey, as: SortKey

  @weekly_kills "weekly_kills"

  tags(["Leaderboards"])

  # A board can hold several rankings, one per `key` (`Gamend.Leaderboards`,
  # *Keys*): every read below ranks within one, `""` (the default) unless
  # `?key=` names another. A board declares its keys as views in its
  # `metadata["views"]` (tabs and key filters; `GamendWeb.LeaderboardViews`).
  @key_param [
    in: :query,
    schema: %Schema{type: :string, default: "", maxLength: 255},
    description:
      "The ranking to read on a board with several (`match`, `match|es_es`); " <>
        "the default ranking when left out. A board's `metadata.views` names its keys."
  ]

  # A board with an all-time ranking (`all_time` on it: a `best` or `incr`
  # board with seasons) reads every season of its slug as one ranking when asked.
  @all_time_param [
    in: :query,
    schema: %Schema{type: :boolean, default: false},
    description:
      "Every season of the board's slug as one ranking, where the board has one " <>
        "(its `all_time`); its own season otherwise."
  ]

  # ---------------------------------------------------------------------------
  # List Leaderboards
  # ---------------------------------------------------------------------------

  operation(:index,
    operation_id: "list_leaderboards",
    security: [%{}, %{"authorization" => []}],
    summary: "List leaderboards",
    description: """
    Return all leaderboards with optional filters. Results are ordered by end date (active/permanent first, then most recently ended).

    **Common use cases:**
    - Get all leaderboards: `GET /api/v1/leaderboards`
    - Get all seasons of a leaderboard: `GET /api/v1/leaderboards?slug=weekly_kills`
    - Get active leaderboard by slug: `GET /api/v1/leaderboards?slug=weekly_kills&active=true`
    - Get only active leaderboards: `GET /api/v1/leaderboards?active=true`
    """,
    parameters: [
      slug: [
        in: :query,
        schema: %Schema{type: :string},
        description:
          "Filter by slug (returns all seasons of that leaderboard, ordered by end date)"
      ],
      active: [
        in: :query,
        schema: %Schema{type: :boolean},
        description: "Filter by active status (omit for all)"
      ],
      order_by: [
        in: :query,
        schema: %Schema{
          type: :string,
          enum: ["ends_at", SortKey.inserted_at()],
          default: "ends_at"
        },
        description:
          "Order results by field. 'ends_at' (default) puts active first, then by end date. 'inserted_at' orders by creation date."
      ],
      starts_after: [
        in: :query,
        schema: %Schema{type: :string, format: OpenApiFormat.date_time()},
        description: "Only leaderboards that started after this time (ISO 8601)"
      ],
      starts_before: [
        in: :query,
        schema: %Schema{type: :string, format: OpenApiFormat.date_time()},
        description: "Only leaderboards that started before this time (ISO 8601)"
      ],
      ends_after: [
        in: :query,
        schema: %Schema{type: :string, format: OpenApiFormat.date_time()},
        description: "Only leaderboards ending after this time (ISO 8601)"
      ],
      ends_before: [
        in: :query,
        schema: %Schema{type: :string, format: OpenApiFormat.date_time()},
        description: "Only leaderboards ending before this time (ISO 8601)"
      ],
      page: [
        in: :query,
        schema: %Schema{type: :integer, default: 1},
        description: "Page number"
      ],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer, default: 25},
        description: "Page size (max 100)"
      ]
    ],
    responses: [
      ok: {"List of leaderboards", "application/json", LeaderboardPage}
    ]
  )

  def index(conn, params) do
    {page, page_size} = Pagination.params(params)

    opts =
      [page: page, page_size: page_size]
      |> maybe_add_slug_filter(params["slug"])
      |> maybe_add_active_filter(params["active"])
      |> maybe_add_order_by(params["order_by"])
      |> maybe_add_datetime_filter(:starts_after, params["starts_after"])
      |> maybe_add_datetime_filter(:starts_before, params["starts_before"])
      |> maybe_add_datetime_filter(:ends_after, params["ends_after"])
      |> maybe_add_datetime_filter(:ends_before, params["ends_before"])

    # Build count opts (exclude pagination and ordering)
    count_opts = Keyword.drop(opts, [:page, :page_size, :order_by])

    leaderboards = Leaderboards.list_leaderboards(opts)
    total_count = Leaderboards.count_leaderboards(count_opts)

    reader = viewer_id(conn)

    reply_page(
      conn,
      Enum.map(leaderboards, &serialize_leaderboard(&1, reader)),
      page,
      page_size,
      total_count
    )
  end

  # ---------------------------------------------------------------------------
  # Get Leaderboard by ID
  # ---------------------------------------------------------------------------

  operation(:show,
    operation_id: "get_leaderboard",
    security: [%{}, %{"authorization" => []}],
    summary: "Get a leaderboard by ID",
    description: "Return details for a specific leaderboard by its ID.",
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Leaderboard details", "application/json", LeaderboardResponse},
      not_found: Schemas.error("Leaderboard not found")
    ]
  )

  def show(conn, %{"id" => id}) do
    case Leaderboards.get_leaderboard(to_string(id)) do
      nil -> not_found(conn)
      leaderboard -> reply_data(conn, serialize_leaderboard(leaderboard, viewer_id(conn)))
    end
  end

  # ---------------------------------------------------------------------------
  # Resolve Slugs (batch)
  # ---------------------------------------------------------------------------

  operation(:resolve,
    operation_id: "resolve_leaderboard_slugs",
    security: [%{}, %{"authorization" => []}],
    summary: "Resolve multiple slugs to active leaderboards",
    description: """
    Accepts an array of leaderboard slugs and returns the currently active
    leaderboard for each slug. If a slug has seasonal leaderboards, the latest
    active season is returned. Slugs with no active leaderboard are omitted
    from the result.
    """,
    request_body: {
      "Slugs to resolve",
      "application/json",
      %Schema{
        type: :object,
        required: [:slugs],
        properties: %{
          slugs: %Schema{
            type: :array,
            items: %Schema{type: :string},
            description: "List of leaderboard slugs to resolve",
            example: [@weekly_kills, "monthly_score"]
          }
        }
      }
    },
    responses: [
      ok: {"Resolved leaderboards", "application/json", LeaderboardsBySlugResponse},
      bad_request: Schemas.error("`slugs` is missing or not an array (missing_param)")
    ]
  )

  def resolve(conn, %{"slugs" => slugs}) when is_list(slugs) do
    resolved = Leaderboards.resolve_slugs(slugs)

    reader = viewer_id(conn)

    reply_data(
      conn,
      Map.new(resolved, fn {slug, lb} -> {slug, serialize_leaderboard(lb, reader)} end)
    )
  end

  def resolve(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "slugs must be an array of slugs")
  end

  # ---------------------------------------------------------------------------
  # List Records
  # ---------------------------------------------------------------------------

  operation(:records,
    operation_id: "list_leaderboard_records",
    security: [%{}, %{"authorization" => []}],
    summary: "List leaderboard records",
    description: "Return ranked records for a leaderboard, best first.",
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ],
      page: [
        in: :query,
        schema: %Schema{type: :integer, default: 1},
        description: "Page number"
      ],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer, default: 25},
        description: "Page size (max 100)"
      ],
      key: @key_param,
      search: [
        in: :query,
        schema: %Schema{type: :string, default: "", maxLength: 100},
        description: "Only the rows whose name holds it, each at its rank on the whole ranking"
      ],
      all_time: @all_time_param
    ],
    responses: [
      ok: {"List of records", "application/json", LeaderboardRecordPage},
      not_found: Schemas.error("Leaderboard not found")
    ]
  )

  def records(conn, %{"id" => id} = params) do
    case Leaderboards.get_leaderboard(to_string(id)) do
      nil ->
        not_found(conn)

      leaderboard ->
        {page, page_size} = Pagination.params(params)
        key = key_param(params)
        search = String.slice(to_string(params["search"] || ""), 0, 100)
        all_time = all_time_param(params)

        records =
          Leaderboards.list_records(leaderboard.id,
            key: key,
            page: page,
            page_size: page_size,
            search: search,
            all_time: all_time
          )

        total_count =
          Leaderboards.count_records(leaderboard.id, key: key, search: search, all_time: all_time)

        reply_page(
          conn,
          serialize_records(conn, records, leaderboard),
          page,
          page_size,
          total_count
        )
    end
  end

  # ---------------------------------------------------------------------------
  # Records Around User
  # ---------------------------------------------------------------------------

  operation(:around,
    operation_id: "list_records_around_user",
    security: [%{}, %{"authorization" => []}],
    summary: "List records around a user",
    description: """
    Return up to `limit` records centered on a user's rank. The window is
    answered as one complete page (`meta.page` 1, `meta.has_more` false); each
    record's `rank` places it on the board. Empty when the user has no record.
    """,
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ],
      user_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "User ID to center around",
        required: true
      ],
      limit: [
        in: :query,
        schema: %Schema{type: :integer, default: 11},
        description: "Total number of records to return"
      ],
      key: @key_param
    ],
    responses: [
      ok: {"Records around the user", "application/json", LeaderboardRecordPage},
      not_found: Schemas.error("Leaderboard not found")
    ]
  )

  def around(conn, %{"id" => id, "user_id" => user_id_str} = params) do
    user_id = Gamend.UUIDv7.cast_or_nil(user_id_str)
    # Clamped like every other page size. This went straight into the query, so
    # `?limit=1000000` dumped the whole leaderboard in one unauthenticated
    # request and a negative value reached the database as a negative LIMIT.
    limit = Gamend.Limits.clamp_page_size(params["limit"], 11)

    case Leaderboards.get_leaderboard(to_string(id)) do
      nil ->
        not_found(conn)

      leaderboard ->
        records =
          Leaderboards.list_records_around_user(leaderboard.id, user_id,
            limit: limit,
            key: key_param(params)
          )

        reply_page(
          conn,
          serialize_records(conn, records, leaderboard),
          1,
          limit,
          length(records)
        )
    end
  end

  # ---------------------------------------------------------------------------
  # Current User's Record
  # ---------------------------------------------------------------------------

  operation(:me,
    operation_id: "get_my_record",
    summary: "Get current user's record",
    description:
      "Return the authenticated user's record and rank on this leaderboard. A guest's " <>
        "record on a public board that lists registered players only comes with " <>
        "`hidden: true`: others never see it, and `rank` is where it would stand.",
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ],
      key: @key_param,
      all_time: @all_time_param
    ],
    responses: [
      ok: {"User's record with rank", "application/json", LeaderboardRecordResponse},
      not_found:
        Schemas.error("Leaderboard not found (not_found), or no record yet (record_not_found)"),
      unauthorized: Schemas.error("Not authenticated")
    ],
    security: [%{"authorization" => []}]
  )

  def me(conn, %{"id" => id} = params) do
    user_id = conn.assigns.current_scope.user_id

    case Leaderboards.get_leaderboard(to_string(id)) do
      nil ->
        not_found(conn)

      leaderboard ->
        case Leaderboards.get_user_record(leaderboard.id, user_id,
               key: key_param(params),
               all_time: all_time_param(params)
             ) do
          {:ok, record} -> reply_data(conn, serialize_record(record, leaderboard))
          {:error, :not_found} -> reply_error(conn, :not_found, "record_not_found")
        end
    end
  end

  # ---------------------------------------------------------------------------
  # Records Ahead of a Score
  # ---------------------------------------------------------------------------

  operation(:above,
    operation_id: "list_records_above",
    security: [%{}, %{"authorization" => []}],
    summary: "List the records just ahead of a score",
    description: """
    Return up to `limit` listed records whose score is strictly better than
    `score` on one ranking (`key`), nearest first: the runs a player at that
    score would overtake next, each with its `rank`. A tie is not ahead. It
    needs no record of the caller's, so a first-timer or a guest (whose own
    record is never listed) can read it. Answered as one complete page.
    """,
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ],
      score: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "The score to look ahead of",
        required: true
      ],
      limit: [
        in: :query,
        schema: %Schema{type: :integer, default: 3},
        description: "How many records (max 100)"
      ],
      key: @key_param
    ],
    responses: [
      ok:
        {"Records ahead of the score, nearest first", "application/json", LeaderboardRecordPage},
      bad_request: Schemas.error("`score` is missing or not an integer (missing_param)"),
      not_found: Schemas.error("Leaderboard not found")
    ]
  )

  def above(conn, %{"id" => id} = params) do
    limit = Gamend.Limits.clamp_page_size(params["limit"], 3)

    with {:ok, score} <- integer_param(params["score"]),
         %{} = leaderboard <- Leaderboards.get_leaderboard(to_string(id)) do
      records =
        Leaderboards.list_records_above(leaderboard.id, score,
          key: key_param(params),
          limit: limit
        )

      reply_page(
        conn,
        serialize_records(conn, records, leaderboard),
        1,
        limit,
        length(records)
      )
    else
      :error -> reply_error(conn, :bad_request, "missing_param", "score must be an integer")
      nil -> not_found(conn)
    end
  end

  # ---------------------------------------------------------------------------
  # Keys
  # ---------------------------------------------------------------------------

  operation(:keys,
    operation_id: "list_leaderboard_keys",
    security: [%{}, %{"authorization" => []}],
    summary: "List a leaderboard's rankings",
    description: """
    Return the keys (rankings) the board holds listed records under, sorted;
    with `prefix`, only those starting with it (`match|` lists every language
    Word match has runs in). A key only guests have played is not listed.
    """,
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Leaderboard ID",
        required: true
      ],
      prefix: [
        in: :query,
        schema: %Schema{type: :string, default: "", maxLength: 255},
        description: "Only keys starting with this"
      ]
    ],
    responses: [
      ok: {"The board's keys", "application/json", LeaderboardKeysResponse},
      not_found: Schemas.error("Leaderboard not found")
    ]
  )

  def keys(conn, %{"id" => id} = params) do
    case Leaderboards.get_leaderboard(to_string(id)) do
      nil ->
        not_found(conn)

      leaderboard ->
        prefix =
          if is_binary(params["prefix"]), do: String.slice(params["prefix"], 0, 255), else: ""

        reply_data(conn, %{keys: Leaderboards.list_keys(leaderboard.id, prefix: prefix)})
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # The ranking a read asks for: `?key=`, else the default `""`. A record's
  # key is at most 255 characters, so a longer one names nothing.
  defp key_param(%{"key" => key}) when is_binary(key), do: String.slice(key, 0, 255)
  defp key_param(_params), do: ""

  defp all_time_param(%{"all_time" => value}), do: value in [true, "true"]
  defp all_time_param(_params), do: false

  defp viewer_id(conn) do
    case conn.assigns[:current_scope] do
      %{user_id: user_id} -> user_id
      _ -> nil
    end
  end

  defp integer_param(value) when is_integer(value), do: {:ok, value}

  defp integer_param(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp integer_param(_value), do: :error

  defp not_found(conn), do: reply_error(conn, :not_found, "not_found")

  # A board as the leaderboards page draws it for the reader asking
  # (`GamendWeb.LeaderboardsLive`): the button beside its title (`action`,
  # `Leaderboards.host_action/2`: `{label, path}`, or null) and whether it
  # has an All time tab (`all_time`, `Leaderboards.all_time?/1`).
  # In the caller's language, as the boards page shows it (`ContentText`).
  defp serialize_leaderboard(lb, reader),
    do: lb |> ContentText.translate() |> Serializers.serialize_leaderboard(reader)

  # A page's rows for the caller: a player they blocked is a row without who
  # it is (`blocked`), as the page draws it (`GamendWeb.LeaderboardsLive`).
  defp serialize_records(conn, records, leaderboard) do
    blocked = Friends.blocked_ids(viewer_id(conn), Enum.map(records, & &1.user_id))

    Enum.map(records, fn record ->
      if MapSet.member?(blocked, record.user_id),
        do: %{record | user: nil} |> serialize_record(leaderboard) |> Map.put(:blocked, true),
        else: serialize_record(record, leaderboard)
    end)
  end

  defp serialize_record(record, leaderboard) do
    base = %{
      rank: record.rank,
      hidden: record.hidden == true,
      blocked: false,
      score: record.score,
      metadata: record.metadata || %{},
      user_metadata: Leaderboard.user_metadata(leaderboard, record.user),
      updated_at: record.updated_at
    }

    base = Map.merge(base, player_fields(record))

    if label = record.label do
      Map.merge(base, %{
        user_id: "",
        username: "",
        display_name: label
      })
    else
      Map.merge(base, %{
        user_id: record.user_id,
        username: (record.user && record.user.username) || "",
        display_name: (record.user && record.user.display_name) || ""
      })
    end
  end

  # What a row's player card shows beside the name, as the page's
  # `player_card/1` draws it: the avatar (`User.public_avatar_url/1`: an
  # uploaded picture or `/icons/<name>.svg?color=<color>`), the host's title
  # under the name and its class (`user_title/1`, `user_title_class/2`) and
  # the host's badge (`user_badge/1`) and mark (`user_mark_text/1`):
  # `Serializers.player_card/1`'s. Empty for a label's row, and for a read
  # that does not load the user.
  defp player_fields(%{user: %User{} = user}),
    do: Map.put(Serializers.player_card(user), :avatar_url, User.public_avatar_url(user) || "")

  defp player_fields(_record),
    do: %{avatar_url: "", title: "", title_class: "", badge: "", mark: ""}

  defp maybe_add_slug_filter(opts, nil), do: opts
  defp maybe_add_slug_filter(opts, ""), do: opts
  defp maybe_add_slug_filter(opts, slug), do: Keyword.put(opts, :slug, slug)

  defp maybe_add_active_filter(opts, true), do: Keyword.put(opts, :active, true)
  defp maybe_add_active_filter(opts, false), do: Keyword.put(opts, :active, false)
  defp maybe_add_active_filter(opts, "true"), do: Keyword.put(opts, :active, true)
  defp maybe_add_active_filter(opts, "false"), do: Keyword.put(opts, :active, false)
  defp maybe_add_active_filter(opts, _), do: opts

  defp maybe_add_order_by(opts, "ends_at"), do: Keyword.put(opts, :order_by, :ends_at)

  defp maybe_add_order_by(opts, SortKey.inserted_at()),
    do: Keyword.put(opts, :order_by, :inserted_at)

  defp maybe_add_order_by(opts, _), do: Keyword.put(opts, :order_by, :ends_at)

  defp maybe_add_datetime_filter(opts, _key, nil), do: opts
  defp maybe_add_datetime_filter(opts, _key, ""), do: opts

  defp maybe_add_datetime_filter(opts, key, value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> Keyword.put(opts, key, datetime)
      {:error, _} -> opts
    end
  end
end
