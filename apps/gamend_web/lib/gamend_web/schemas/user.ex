defmodule GamendWeb.Schemas.LinkedProviders do
  @moduledoc "Which sign-in methods an account has, as `Accounts.get_linked_providers/1` reports them."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "LinkedProviders",
    description: "Which sign-in methods are linked to the account",
    type: :object,
    properties: %{
      google: %Schema{type: :boolean},
      facebook: %Schema{type: :boolean},
      github: %Schema{type: :boolean},
      discord: %Schema{type: :boolean},
      apple: %Schema{type: :boolean},
      steam: %Schema{type: :boolean},
      device: %Schema{type: :boolean}
    },
    required: [:google, :facebook, :github, :discord, :apple, :steam, :device]
  })
end

defmodule GamendWeb.Schemas.AccountBan do
  @moduledoc "A ban on the signed-in account, as `GET /me` sends it."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "AccountBan",
    description:
      "The account is banned: it can read and delete itself, every other call answers 403 `account_banned`",
    type: :object,
    properties: %{
      expires_at: %Schema{
        type: :string,
        format: :"date-time",
        nullable: true,
        description: "When the ban ends; null for a permanent ban"
      },
      reason: %Schema{type: :string, description: "Why, for the player; may be empty"}
    },
    required: [:expires_at, :reason]
  })
end

defmodule GamendWeb.Schemas.CurrentUser do
  @moduledoc "The signed-in user, as `GET /me` sends it: the only user shape carrying email."
  require OpenApiSpex
  alias GamendWeb.Schemas.FreeForm
  alias GamendWeb.Schemas.LinkedProviders
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "CurrentUser",
    description: "The authenticated user",
    type: :object,
    properties: %{
      id: %Schema{type: :string, format: :uuid},
      email: %Schema{type: :string, description: "Empty for accounts without one"},
      profile_url: %Schema{
        type: :string,
        description:
          "The avatar: an image we host, or one of the server's icons (`/icons/<name>.svg?color=<color>`), one the user's id gives them when they set none"
      },
      username: %Schema{type: :string, description: "Unique handle"},
      display_name: %Schema{type: :string, description: "Chosen name"},
      metadata: FreeForm.metadata(),
      lobby_id: %Schema{type: :string, description: "Current lobby id, or empty"},
      party_id: %Schema{type: :string, description: "Current party id, or empty"},
      is_online: %Schema{type: :boolean},
      last_seen_at: %Schema{type: :string, format: :"date-time"},
      linked_providers: LinkedProviders,
      has_password: %Schema{type: :boolean, description: "Whether a password is set"},
      ban: %Schema{
        allOf: [GamendWeb.Schemas.AccountBan],
        nullable: true,
        description: "The account's ban while it is banned, else null"
      },
      card: GamendWeb.Schemas.PlayerCard
    },
    required: [
      :id,
      :email,
      :profile_url,
      :username,
      :display_name,
      :metadata,
      :lobby_id,
      :party_id,
      :is_online,
      :last_seen_at,
      :linked_providers,
      :has_password,
      :ban,
      :card
    ]
  })
end

defmodule GamendWeb.Schemas.PublicUser do
  @moduledoc """
  Another user, as `GET /users` and `GET /users/:id` send them: the member-list
  row with metadata cut to the public keys, the avatar for a signed-in caller
  only, and the presence always blank.
  """
  require OpenApiSpex
  alias Gamend.Friends.Standing
  alias GamendWeb.Schemas.FreeForm
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "PublicUser",
    description: "A user as anyone may see them",
    type: :object,
    properties: %{
      id: %Schema{type: :string, format: :uuid},
      username: %Schema{type: :string, description: "Unique handle"},
      display_name: %Schema{type: :string, description: "Chosen name"},
      metadata:
        FreeForm.metadata(
          description:
            "User metadata, restricted to the keys named by the :public_user_metadata_keys setting. Empty by default."
        ),
      profile_url: %Schema{
        type: :string,
        description:
          "The avatar: an image we host, or one of the server's icons (`/icons/<name>.svg?color=<color>`), one the user's id gives them when they set none. Empty when signed out"
      },
      is_online: %Schema{
        type: :boolean,
        description: "Always false here: presence is for friends and members of a shared room"
      },
      is_activated: %Schema{type: :boolean},
      last_seen_at: %Schema{
        type: :string,
        format: :"date-time",
        description: "Always 1970-01-01T00:00:00Z here, as `is_online` is always false"
      },
      card: GamendWeb.Schemas.PlayerCard,
      friendship: %Schema{
        type: :string,
        enum: Standing.all(),
        description:
          "What the user is to the caller: `friend`; `sent`, the caller's friend request waits; " <>
            "`blocked`, the caller blocked them; else `none`, which is also what a signed-out " <>
            "caller and a player who blocked the caller read"
      }
    },
    required: [
      :id,
      :username,
      :display_name,
      :profile_url,
      :metadata,
      :is_online,
      :is_activated,
      :last_seen_at,
      :card,
      :friendship
    ]
  })
end

defmodule GamendWeb.Schemas.PublicUserPage do
  @moduledoc "A page of users from a search."
  use GamendWeb.Schemas.Envelope, page: GamendWeb.Schemas.PublicUser
end

defmodule GamendWeb.Schemas.PlayerStats do
  @moduledoc "The counters `Gamend.Accounts.player_stats/0` returns."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "PlayerStats",
    description: "Player counts, cached for up to a minute",
    type: :object,
    properties: %{
      players_online: %Schema{type: :integer},
      players_total: %Schema{type: :integer},
      players_offline: %Schema{type: :integer},
      players_in_lobbies: %Schema{type: :integer},
      players_in_parties: %Schema{type: :integer}
    },
    required: [
      :players_online,
      :players_total,
      :players_offline,
      :players_in_lobbies,
      :players_in_parties
    ]
  })
end

defmodule GamendWeb.Schemas.PlayerStatsResponse do
  @moduledoc "Player counts under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.PlayerStats
end

defmodule GamendWeb.Schemas.CurrentUserResponse do
  @moduledoc "The signed-in user under `data`; every profile change answers it."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.CurrentUser
end

defmodule GamendWeb.Schemas.PublicUserResponse do
  @moduledoc "One user under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.PublicUser
end

defmodule GamendWeb.Schemas.AvatarIcon do
  @moduledoc "One of the site's icons a person picks as their avatar (`Gamend.Icons.picks/0`)."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "AvatarIcon",
    description: "An icon the avatar picker offers",
    type: :object,
    properties: %{
      key: %Schema{type: :string, description: "Its name, `rocket-launch`: what `icon` sends"},
      url: %Schema{
        type: :string,
        description: "The SVG, a path on the server (`/icons/<name>.svg`): a 24 px solid heroicon"
      }
    },
    required: [:key, :url]
  })
end

defmodule GamendWeb.Schemas.AvatarIconColor do
  @moduledoc "A colour an avatar icon is drawn in (`Gamend.Icons.colors/0`)."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "AvatarIconColor",
    description: "A colour the avatar picker offers",
    type: :object,
    properties: %{
      key: %Schema{
        type: :string,
        description:
          "Its name, the theme's (`primary`, `info`, `success`, `warning`, `error`): what " <>
            "`color` sends"
      },
      css: %Schema{
        type: :string,
        description:
          "What the site draws it with: `var(--color-<name>)`, the theme's own, or a host's CSS colour"
      }
    },
    required: [:key, :css]
  })
end

defmodule GamendWeb.Schemas.AvatarIconLit do
  @moduledoc "What the caller's avatar picker shows lit (`GamendWeb.AvatarForm.lit/1`)."
  require OpenApiSpex
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "AvatarIconLit",
    description: "The icon and the colour the caller's avatar picker shows lit",
    type: :object,
    properties: %{
      icon: %Schema{
        type: :string,
        description: "The icon lit (the one picked, else the account's own), \"\" for a picture"
      },
      color: %Schema{
        type: :string,
        description:
          "The colour lit: the icon's, else the one an icon picked next takes; \"\" for none"
      }
    },
    required: [:icon, :color]
  })
end

defmodule GamendWeb.Schemas.AvatarIcons do
  @moduledoc "The avatar picker's icons and colours, in the site's order."
  require OpenApiSpex
  alias GamendWeb.Schemas.{AvatarIcon, AvatarIconColor}
  alias OpenApiSpex.Schema

  OpenApiSpex.schema(%{
    title: "AvatarIcons",
    description: "The icons and colours the settings page's avatar picker offers",
    type: :object,
    properties: %{
      icons: %Schema{type: :array, items: AvatarIcon},
      colors: %Schema{type: :array, items: AvatarIconColor}
    },
    required: [:icons, :colors]
  })
end

defmodule GamendWeb.Schemas.AvatarIconLitResponse do
  @moduledoc "What the caller's avatar picker shows lit under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.AvatarIconLit
end

defmodule GamendWeb.Schemas.AvatarIconsResponse do
  @moduledoc "The avatar picker's icons and colours under `data`."
  use GamendWeb.Schemas.Envelope, data: GamendWeb.Schemas.AvatarIcons
end
