defmodule GamendWeb.Schemas.Leaderboard do
  @moduledoc "A leaderboard as `GamendWeb.Api.V1.LeaderboardController` sends it."
  require OpenApiSpex
  alias GamendWeb.Schemas.FreeForm
  alias OpenApiSpex.Schema

  require Gamend.SortDirection, as: SortDirection
  require Gamend.Leaderboards.ScoreOperator, as: ScoreOperator

  OpenApiSpex.schema(%{
    title: "Leaderboard",
    description: "A leaderboard (one season of a slug)",
    type: :object,
    properties: %{
      id: %Schema{type: :string, format: :uuid},
      slug: %Schema{
        type: :string,
        description: "Human-readable identifier in any script, shared by every season"
      },
      title: %Schema{type: :string},
      description: %Schema{type: :string},
      icon_url: %Schema{
        type: :string,
        description: "Empty when unset (the client applies its own default)"
      },
      sort_order: %Schema{
        type: :string,
        enum: [SortDirection.desc(), SortDirection.asc()],
        description: "`desc`: higher is better; `asc`: lower is better"
      },
      operator: %Schema{
        type: :string,
        enum: ScoreOperator.all(),
        description: "How a submitted score combines with the stored one"
      },
      starts_at: %Schema{type: :string, format: :"date-time", nullable: true},
      ends_at: %Schema{
        type: :string,
        format: :"date-time",
        nullable: true,
        description: "Null for a permanent leaderboard"
      },
      is_active: %Schema{type: :boolean, description: "Still accepting scores"},
      all_time: %Schema{
        type: :boolean,
        description:
          "Has an all-time ranking (a `best` or `incr` board with seasons): its records read " <>
            "with `all_time=true` rank every season of the slug as one"
      },
      action: %Schema{
        type: :object,
        nullable: true,
        description:
          "Where the board is climbed, for the reader asking (the host's): the button " <>
            "beside its title. Null for none.",
        properties: %{
          label: %Schema{type: :string},
          path: %Schema{type: :string, description: "A path on the site, `/games/spanish`"}
        },
        required: [:label, :path]
      },
      metadata: FreeForm.metadata(),
      user_metadata_keys: %Schema{
        type: :array,
        items: %Schema{type: :string},
        description:
          "What of each player's metadata the board's records carry in `user_metadata`: " <>
            "top-level keys or dotted paths (`player.pass_level`). Empty for none"
      },
      inserted_at: %Schema{type: :string, format: :"date-time"},
      updated_at: %Schema{type: :string, format: :"date-time"}
    },
    required: [
      :id,
      :slug,
      :title,
      :description,
      :icon_url,
      :sort_order,
      :operator,
      :starts_at,
      :ends_at,
      :is_active,
      :all_time,
      :action,
      :metadata,
      :user_metadata_keys,
      :inserted_at,
      :updated_at
    ],
    example: %{
      id: "0198c0de-0001-7000-8000-000000000001",
      slug: "weekly_kills",
      title: "Weekly Kills",
      description: "Get the most kills this week!",
      icon_url: "",
      sort_order: SortDirection.desc(),
      operator: ScoreOperator.incr(),
      starts_at: "2025-12-02T00:00:00Z",
      ends_at: nil,
      is_active: true,
      all_time: false,
      action: %{label: "Play", path: "/play"},
      metadata: %{},
      user_metadata_keys: [],
      inserted_at: "2025-12-02T10:00:00Z",
      updated_at: "2025-12-02T10:00:00Z"
    }
  })
end

defmodule GamendWeb.Schemas.LeaderboardRecord do
  @moduledoc """
  One ranked row. A record is a user's, or a label's (a team, a guild): a
  label record has empty `user_id` and `username`, and its text in
  `display_name`.
  """
  require OpenApiSpex
  alias GamendWeb.Schemas.FreeForm
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "LeaderboardRecord",
    description: "A ranked leaderboard record",
    type: :object,
    properties: %{
      rank: %Schema{type: :integer, description: "1 is the top of the board"},
      hidden: %Schema{
        type: :boolean,
        description:
          "True on a guest's own record that the board does not list (the server " <>
            "requires an account to be listed): `rank` is where it would stand. " <>
            "Register to be listed."
      },
      blocked: %Schema{
        type: :boolean,
        description:
          "True on the row of a player the caller blocked: `user_id` is theirs " <>
            "(to unblock them), and the name, the avatar and the rest of who they " <>
            "are is empty. Draw it as a blocked player."
      },
      user_id: %Schema{type: :string, description: "Empty for a label record"},
      username: %Schema{type: :string, description: "Empty for a label record"},
      display_name: %Schema{
        type: :string,
        description: "The user's display name, or the label's text"
      },
      score: %Schema{type: :integer},
      avatar_url: %Schema{
        type: :string,
        description:
          "The user's avatar: an uploaded picture, or `/icons/<name>.svg?color=<color>`. " <>
            "Empty for a label record"
      },
      title: %Schema{
        type: :string,
        description: "The host's line under the name (a rank, a title); empty for none"
      },
      title_class: %Schema{
        type: :string,
        description: "The host's look for that line (a CSS class on the website); empty for none"
      },
      badge: %Schema{
        type: :string,
        description: "The host's badge beside the name (Pro); empty for none"
      },
      mark: %Schema{
        type: :string,
        description: "What the host draws on the avatar (a level); empty for none"
      },
      metadata: FreeForm.metadata(description: "Per-record metadata"),
      user_metadata:
        FreeForm.metadata(
          description:
            "The player's metadata at the board's `user_metadata_keys`, each in its place " <>
              ~S|(`player.pass_level` sends `{"player": {"pass_level": 7}}`), read with the row. | <>
              "Empty for a label record and for a board that names none"
        ),
      updated_at: %Schema{type: :string, format: :"date-time"}
    },
    required: [
      :rank,
      :hidden,
      :blocked,
      :user_id,
      :username,
      :display_name,
      :score,
      :avatar_url,
      :title,
      :title_class,
      :badge,
      :mark,
      :metadata,
      :user_metadata,
      :updated_at
    ],
    example: %{
      rank: 1,
      hidden: false,
      blocked: false,
      user_id: "0198c0de-0002-7000-8000-000000000002",
      username: "progamer123-4821",
      display_name: "ProGamer123",
      score: 5000,
      avatar_url: "/icons/rocket-launch.svg?color=info",
      title: "",
      title_class: "",
      badge: "",
      mark: "7",
      metadata: %{weapon: "sword"},
      user_metadata: %{player: %{pass_level: 7}},
      updated_at: "2025-12-02T10:00:00Z"
    }
  })
end

defmodule GamendWeb.Schemas.LeaderboardsBySlug do
  @moduledoc "The active season of each resolved slug, keyed by slug."
  require OpenApiSpex
  alias GamendWeb.Schemas.Leaderboard

  OpenApiSpex.schema(%{
    title: "LeaderboardsBySlug",
    description: "Slug to its active leaderboard; a slug with none is left out",
    type: :object,
    additionalProperties: Leaderboard
  })
end

defmodule GamendWeb.Schemas.LeaderboardPage do
  @moduledoc "A page of leaderboards."
  use GamendWeb.Schemas.Envelope, page: GamendWeb.Schemas.Leaderboard
end

defmodule GamendWeb.Schemas.LeaderboardResponse do
  @moduledoc "One leaderboard under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.Leaderboard
end

defmodule GamendWeb.Schemas.LeaderboardsBySlugResponse do
  @moduledoc "Resolved slugs under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.LeaderboardsBySlug
end

defmodule GamendWeb.Schemas.LeaderboardRecordPage do
  @moduledoc "A page of leaderboard records."
  use GamendWeb.Schemas.Envelope, page: GamendWeb.Schemas.LeaderboardRecord
end

defmodule GamendWeb.Schemas.LeaderboardRecordResponse do
  @moduledoc "One leaderboard record under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.LeaderboardRecord
end

defmodule GamendWeb.Schemas.LeaderboardKeys do
  @moduledoc """
  A leaderboard's keys (its rankings), sorted. An object, not a bare list:
  a list under `data` is a page (R15), and the keys are few and never paged.
  """
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "LeaderboardKeys",
    description: "The keys the board holds listed records under",
    type: :object,
    properties: %{
      keys: %Schema{
        type: :array,
        items: %Schema{type: :string},
        example: ["match", "match|es_es", "match|fr"]
      }
    },
    required: [:keys]
  })
end

defmodule GamendWeb.Schemas.LeaderboardKeysResponse do
  @moduledoc "A leaderboard's keys (its rankings) under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.LeaderboardKeys
end
