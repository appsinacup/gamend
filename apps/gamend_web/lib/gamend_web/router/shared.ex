defmodule GamendWeb.Router.Shared do
  @moduledoc """
  Route macros a host app mounts to get the server's HTTP surface.

  A host owns its own router; this module supplies the routes rather than
  imposing a router, so you choose which surfaces exist. Import it, declare the
  pipelines, then call the groups you want:

      defmodule MyGame.Router do
        use Phoenix.Router
        import GamendWeb.Router.Shared

        gamend_pipelines()

        gamend_api_routes()
        gamend_public_api_routes()
        gamend_current_user_routes(GamendWeb.Router.Shared.current_user_on_mount(),
          do: gamend_signed_in_routes()
        )
        gamend_admin_live_routes(GamendWeb.Router.Shared.require_admin_on_mount())
      end

  Leaving a group out removes those endpoints entirely — that is the supported
  way to ship a smaller surface, rather than deleting files from the dependency.

  ## Groups

  | Macro | Mounts |
  |---|---|
  | `gamend_pipelines/0` | The `:browser`, `:api`, `:api_auth` and `:api_admin` pipelines the rest expect. Call it first. |
  | `gamend_api_routes/0` | Auth, current user, lobbies, chat, KV, groups, parties, friends, notifications, quests, tournaments, matchmaking - the whole player-facing API. |
  | `gamend_public_api_routes/0` | Unauthenticated listings, each behind its own `LIST_*_ENABLED` flag. |
  | `gamend_api_auth_routes/0`, `gamend_oauth_routes/0` | Login, registration and the OAuth provider flows. |
  | `gamend_api_docs_routes/0` | The OpenAPI spec and Swagger UI at `/api/docs`. |
  | `gamend_current_user_routes/3` | The public LiveViews. Takes the `on_mount` hooks from `current_user_on_mount/0`. |
  | `gamend_signed_in_routes/2` | The signed-in LiveViews (chat, settings, notifications), in the `do` of `gamend_current_user_routes/3`, so moving between them and the public pages keeps the socket. |
  | `gamend_admin_live_routes/1` | The `/admin` console. Takes the `on_mount` hook from `require_admin_on_mount/0`. |
  | `gamend_admin_api_routes/0` | Admin HTTP mirrors of every console action. |
  | `gamend_static_page_routes/0`, `gamend_support_routes/0` | Host pages and support endpoints. |
  | `gamend_search_routes/0` | The site search palette's JSON index. Already mounted by `gamend_static_page_routes/0`. |
  | `gamend_configured_page_fallback_routes/0` | Catch-all for theme-configured pages. Mount **last**. |

  The narrower macros (`gamend_chat_api_routes/0`,
  `gamend_quest_api_routes/0` and so on) are the pieces the aggregate
  macros above are built from; call them directly when you want one subsystem
  without its neighbours.

  ## Leaving out one page

  Three macros take `except:`, a literal list, for a page or route a product
  does not have. The link to it goes with it (`GamendWeb.MountedRoutes`).

      gamend_api_routes(except: [:payments_catalog, :stripe_checkout, :report])
      gamend_signed_in_routes(except: [:chat, :store, :groups, :friends])
      gamend_current_user_routes(on_mount, except: [:groups, :tournaments, :redeem, :report, :play])

  Each names only what its own macro mounts, so a feature with pages in two
  macros (`:groups`, `:report`) is left out of both. `:friends` and `:groups`
  on the authenticated macro also drop those tabs from account settings. To
  have your own page instead, leave core's out and route yours at the same
  path in the macro's `do` block.
  """

  @moved_to_router ~w(web_chat web_friends web_groups web_tournaments web_store web_redeem play
                      stripe_checkout_api list_payments_catalog)a

  # `'inline-speculation-rules'`: the rules `live_nav.js` writes as a link is
  # pressed (`startPressPrefetch`) are an inline `<script
  # type="speculationrules">`, JSON the browser never runs; the keyword lets
  # that type only, no inline script.
  @browser_csp "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' 'inline-speculation-rules'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob: https:; connect-src 'self' wss:; font-src 'self' data:; frame-src 'self' blob:; frame-ancestors 'self'"
  @swagger_csp "default-src 'self'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; img-src 'self' data: https:; connect-src 'self' wss:; font-src 'self' data:; frame-src 'self' blob:; frame-ancestors 'self'"
  # Oban Web serves its own JS/CSS from 'self' but its root layout emits a
  # nonce'd inline <script>, which the strict browser CSP would block. This
  # scoped policy (admin-only /admin/oban) allows it, mirroring :swagger_browser.
  @oban_csp "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self' wss:; font-src 'self' data:; frame-ancestors 'self'"

  def browser_headers, do: %{"content-security-policy" => @browser_csp}
  def swagger_headers, do: %{"content-security-policy" => @swagger_csp}
  def oban_headers, do: %{"content-security-policy" => @oban_csp}

  def require_admin_on_mount do
    [
      {GamendWeb.OnMount.Locale, :default},
      {GamendWeb.UserAuth, :require_admin},
      {GamendWeb.OnMount.Theme, :mount_theme},
      {GamendWeb.OnMount.TrackConnection, :default},
      {GamendWeb.OnMount.SeoTitle, :default}
    ]
  end

  def require_authenticated_on_mount do
    [
      {GamendWeb.OnMount.Locale, :default},
      {GamendWeb.UserAuth, :require_authenticated},
      {GamendWeb.OnMount.Theme, :mount_theme},
      {GamendWeb.OnMount.TrackConnection, :default},
      {GamendWeb.OnMount.SeoTitle, :default}
    ]
  end

  def current_user_on_mount do
    [
      {GamendWeb.OnMount.Locale, :default},
      {GamendWeb.UserAuth, :mount_route_scope},
      {GamendWeb.OnMount.Theme, :mount_theme},
      {GamendWeb.OnMount.TrackConnection, :default},
      {GamendWeb.OnMount.SeoTitle, :default}
    ]
  end

  # These flags closed a page or route. Ignored, each would silently reopen
  # what a host closed, a payment route among them, so a build still setting
  # one fails with what to write instead.
  @doc false
  @spec refuse_moved_flags!() :: :ok
  def refuse_moved_flags! do
    moved =
      for {key, false} <- Application.get_env(:gamend_web, GamendWeb.Features, []),
          key in @moved_to_router,
          do: key

    if moved != [] do
      raise ArgumentError, """
      `config :gamend_web, GamendWeb.Features` sets #{inspect(moved)} to false, which no \
      longer closes anything. Remove those keys and leave the pages out of your router \
      instead, with `except:` on its macros (see `GamendWeb.Router.Shared`).
      """
    end

    :ok
  end

  # `except:` read at compile time, so a typo fails the build.
  defp catalog_listing!(opts) do
    case Keyword.get(opts, :payments_catalog, :all) do
      listing when listing in [:all, :stores] ->
        listing

      other ->
        raise ArgumentError,
              "payments_catalog: takes :all or :stores, got: #{Macro.to_string(other)}"
    end
  end

  defp except!(opts, known) do
    except = Keyword.get(opts, :except, [])

    unless is_list(except) and Enum.all?(except, &(&1 in known)) do
      raise ArgumentError,
            "except: takes a literal list of #{inspect(known)}, got: #{Macro.to_string(except)}"
    end

    except
  end

  defmacro gamend_pipelines do
    refuse_moved_flags!()

    quote do
      alias GamendWeb.Router.Shared, as: RouterShared

      pipeline :browser do
        plug :accepts, ["html"]
        plug :fetch_session
        plug :fetch_live_flash
        plug :put_root_layout, html: {GamendWeb.Layouts, :root}
        plug :protect_from_forgery
        plug :put_secure_browser_headers, RouterShared.browser_headers()
        plug GamendWeb.Plugs.CaptchaCsp
        plug GamendWeb.Plugs.PageMeta
        plug :fetch_current_scope_for_user
        plug :store_return_to
        plug GamendWeb.Plugs.ColorMode
      end

      pipeline :api do
        plug :accepts, ["json"]
        plug OpenApiSpex.Plug.PutApiSpec, module: GamendWeb.ApiSpec
      end

      # Sign-ins only: a cap on how many are served at once (`LoginGate`).
      pipeline :api_login_gate do
        plug GamendWeb.Plugs.LoginGate
      end

      # A sign-in from a guest's client: the guest, merged into the account
      # it signs in to (`GamendWeb.Auth.GuestCaller`).
      pipeline :api_guest do
        plug GamendWeb.Auth.GuestCaller
      end

      pipeline :oauth_callback do
        plug :accepts, ["html", "json"]
        plug :fetch_session
        plug :fetch_live_flash
        plug :put_root_layout, html: {GamendWeb.Layouts, :root}
        plug :put_secure_browser_headers, RouterShared.browser_headers()
        plug GamendWeb.Plugs.CaptchaCsp
        plug :fetch_current_scope_for_user
        plug GamendWeb.Plugs.ColorMode
      end

      # A banned account (`Gamend.Bans`) is refused on both: 403 `account_banned`.
      # A write sent with an `Idempotency-Key` runs once
      # (`GamendWeb.Plugs.Idempotency`), on a host's routes through here too.
      pipeline :api_auth do
        plug GamendWeb.Auth.Pipeline
        plug GamendWeb.Plugs.AccountBan
        plug GamendWeb.Plugs.Idempotency
      end

      pipeline :api_optional_auth do
        plug GamendWeb.Auth.OptionalPipeline
        plug GamendWeb.Plugs.AccountBan
      end

      # Signed in, banned or not: what a banned account may still do.
      pipeline :api_auth_while_banned do
        plug GamendWeb.Auth.Pipeline
        plug GamendWeb.Plugs.Idempotency
      end

      pipeline :api_admin do
        plug GamendWeb.Plugs.RequireAdminApi
      end

      pipeline :mailbox_preview_enabled do
        plug GamendWeb.Plugs.MailboxPreviewEnabled
      end

      pipeline :swagger_browser do
        plug :accepts, ["html"]
        plug :fetch_session
        plug :fetch_live_flash
        plug :put_root_layout, html: {GamendWeb.Layouts, :root}
        plug :protect_from_forgery
        plug :put_secure_browser_headers, RouterShared.swagger_headers()
        plug :fetch_current_scope_for_user
      end

      pipeline :oban_browser do
        plug :accepts, ["html"]
        plug :fetch_session
        plug :fetch_live_flash
        plug :put_root_layout, html: {GamendWeb.Layouts, :root}
        plug :protect_from_forgery
        plug :put_secure_browser_headers, RouterShared.oban_headers()
        plug :fetch_current_scope_for_user
      end

      pipeline :openapi_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :openapi
      end

      pipeline :list_users_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_users
      end

      pipeline :user_image_uploads_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :user_image_uploads
      end

      pipeline :list_lobbies_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_lobbies
      end

      pipeline :list_groups_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_groups
      end

      pipeline :list_leaderboards_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_leaderboards
      end

      pipeline :list_quests_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_quests
      end

      pipeline :list_matchmaking_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :list_matchmaking
      end

      pipeline :public_stats_gate do
        plug GamendWeb.Plugs.FeatureGate, feature: :public_stats
      end

      pipeline :metrics_auth do
        plug GamendWeb.Plugs.MetricsAuth
      end

      # The search index is JSON on a browser path, so neither existing
      # pipeline fits: `:browser` is `accepts ["html"]` and 406s the fetch,
      # while anything under `/api` is skipped by both `LocalePath` and the
      # session plug — and this needs both, the locale to translate into and
      # the session to know who is asking.
      pipeline :gamend_search_json do
        plug :accepts, ["json"]
        plug :fetch_session
        plug :fetch_current_scope_for_user
      end
    end
  end

  @doc """
  The site search palette's index.

  Mounted by `gamend_static_page_routes/0`, so a host gets it with the rest of
  the static pages; call it directly when mounting those is not wanted. The
  `.json` suffix is load-bearing on hosts that assert every page has a locale
  prefix — this one deliberately has none, and carries its locale in a query
  parameter instead.
  """
  defmacro gamend_search_routes do
    quote do
      scope "/", GamendWeb do
        pipe_through :gamend_search_json

        get "/search/index.json", SearchIndexController, :show
        get "/search/query.json", SearchIndexController, :query
      end
    end
  end

  @doc """
  Core's static pages. `:home` swaps the controller behind `/` for a host's own
  (action `:home`); overriding by declaring the route first would compile to an
  unreachable clause.
  """
  defmacro gamend_static_page_routes(opts \\ []) do
    home = Keyword.get(opts, :home, quote(do: GamendWeb.PageController))

    quote do
      # Its own scope, so a host controller is not resolved under GamendWeb.
      scope "/" do
        pipe_through :browser

        get "/", unquote(home), :home
      end

      scope "/", GamendWeb do
        pipe_through :browser

        get "/privacy", PageController, :privacy
        get "/data_deletion", PageController, :data_deletion
        get "/terms", PageController, :terms
        get "/ui", PageController, :ui
      end

      # `/icons/*` is not routed: the endpoint serves it with the static files
      # (`GamendWeb.Plugs.Icons`), ahead of the rate limiter and the session.

      # An email's unsubscribe link. The POST has no pipeline on purpose: a
      # mail client's one-click unsubscribe (RFC 8058) carries no CSRF token
      # and no session, and the signed link is the proof.
      scope "/", GamendWeb do
        pipe_through :browser

        get "/notifications/unsubscribe/:token", NotificationUnsubscribeController, :show
      end

      scope "/", GamendWeb do
        post "/notifications/unsubscribe/:token", NotificationUnsubscribeController, :create
      end

      gamend_search_routes()

      # Serve stored objects. The local backend serves the bytes; a private S3
      # bucket (no public_url) redirects to a freshly signed link.
      scope "/", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through :browser

        get "/storage/*key", StorageController, :show
      end
    end
  end

  @doc """
  Every core API route. `:chat_update` swaps the controller behind
  `PATCH /api/v1/chat/messages/:id`; core's own moderates an edit as a send
  (`Gamend.Chat.update_message/3`).

  `except:` leaves out `:payments_catalog` and `:stripe_checkout`, for a host
  that sells through its own page and picks the row itself, and `:report`.
  `payments_catalog: :stores` keeps the catalog for an app's store buttons but
  lists only the app stores' rows, never Stripe's (`gamend_payments_catalog_api_routes/1`).
  """
  defmacro gamend_api_routes(opts \\ []) do
    chat_update = Keyword.get(opts, :chat_update, quote(do: ChatController))
    except = except!(opts, [:payments_catalog, :stripe_checkout, :report])
    catalog = catalog_listing!(opts)

    payments_catalog_routes =
      if :payments_catalog not in except,
        do: quote(do: gamend_payments_catalog_api_routes(unquote(catalog)))

    stripe_checkout_routes =
      if :stripe_checkout not in except, do: quote(do: gamend_stripe_checkout_api_routes())

    report_routes = if :report not in except, do: quote(do: gamend_report_api_routes())

    quote do
      gamend_api_docs_routes()
      gamend_public_api_routes()
      unquote(payments_catalog_routes)
      gamend_quest_api_routes()
      gamend_group_api_routes()
      gamend_kv_api_routes()
      unquote(stripe_checkout_routes)
      gamend_account_lobby_api_routes()
      gamend_friend_notification_api_routes()
      gamend_group_mutation_api_routes()
      gamend_hook_leaderboard_party_api_routes()
      gamend_tournament_api_routes()
      gamend_matchmaking_api_routes()
      unquote(report_routes)
      gamend_chat_api_routes(update: unquote(chat_update))
      gamend_admin_api_routes()
      gamend_api_auth_routes()
    end
  end

  defmacro gamend_api_docs_routes do
    quote do
      scope "/api" do
        pipe_through [:api, :openapi_gate]

        get "/openapi", OpenApiSpex.Plug.RenderSpec, []
      end

      scope "/api" do
        pipe_through [:swagger_browser, :openapi_gate]

        get "/docs", GamendWeb.SwaggerController, :index
      end
    end
  end

  defmacro gamend_public_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through :api

        get "/health", HealthController, :index
        get "/time", TimeController, :show
        get "/time_zones", TimeController, :time_zones
        get "/avatar_icons", MeController, :avatar_icons
        # A local upload ticket's URL: its signed token is the authorization,
        # as an S3 presigned URL's signature is, so no session.
        put "/storage/upload", StorageController, :upload
        post "/register/resend", SessionController, :resend_confirmation
        post "/password/reset", SessionController, :request_password_reset
        post "/login/code", SessionController, :request_login_code
        delete "/logout", SessionController, :delete
        post "/payments/webhooks/stripe", PaymentWebhookController, :stripe
        post "/payments/webhooks/google", PaymentWebhookController, :google
        post "/payments/webhooks/apple", PaymentWebhookController, :apple
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_login_gate, :api_guest]

        post "/login", SessionController, :create
        post "/register", SessionController, :register
        post "/register/confirm", SessionController, :confirm_registration
        post "/password/reset/confirm", SessionController, :reset_password
        post "/login/code/confirm", SessionController, :login_with_code
        post "/login/device", SessionController, :create_device
        post "/refresh", SessionController, :refresh
      end

      # Before the listing scopes: "/users/stats" would otherwise be captured
      # by "/users/:id", and "/quests/stats" by "/quests/:key".
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :public_stats_gate]

        get "/stats", StatsController, :show
        get "/users/stats", UserController, :stats
        get "/lobbies/stats", LobbyController, :stats
        get "/parties/stats", PartyController, :stats
        get "/quests/stats", QuestController, :stats
        get "/signaling/stats", SignalingController, :stats
        get "/matchmaking/stats", MatchmakingController, :stats
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_optional_auth, :list_users_gate]

        get "/users", UserController, :index
        get "/users/by_username/:username", UserController, :show_by_username
        get "/users/:id", UserController, :show
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :list_lobbies_gate]

        get "/lobbies", LobbyController, :index
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :list_groups_gate]

        get "/groups", GroupController, :index
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_optional_auth, :list_leaderboards_gate]

        get "/leaderboards", LeaderboardController, :index
        post "/leaderboards/resolve", LeaderboardController, :resolve
        get "/leaderboards/:id", LeaderboardController, :show
        get "/leaderboards/:id/records", LeaderboardController, :records
        get "/leaderboards/:id/records/around/:user_id", LeaderboardController, :around
        get "/leaderboards/:id/records/above", LeaderboardController, :above
        get "/leaderboards/:id/keys", LeaderboardController, :keys
      end
    end
  end

  @doc """
  The public price list: every active product with its provider row, id and
  price. Left out by a host whose price depends on who asks, since the listing
  names every row, cheaper ones included. With `:stores` it lists only the app
  stores' rows (`Gamend.Payments.ProviderId.stores/0`), whose prices the store
  sets, so an app still finds its product ids while no Stripe row is named.
  """
  defmacro gamend_payments_catalog_api_routes(listing \\ :all) do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through :api

        get "/payments/catalog", PaymentController, :catalog,
          private: %{payments_catalog: unquote(listing)}
      end
    end
  end

  @doc """
  A signed-in client opens a Stripe Checkout for any active Stripe row it
  names. Left out by a host that sells only through its own page, which calls
  `Gamend.Payments.create_stripe_checkout/3` and picks the row itself. The
  billing portal comes with it, for what was bought here.
  """
  defmacro gamend_stripe_checkout_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        post "/payments/checkout/stripe", PaymentController, :stripe_checkout
        post "/payments/stripe/portal", PaymentController, :stripe_portal
      end
    end
  end

  defmacro gamend_tournament_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api]

        get "/tournaments", TournamentController, :index
        get "/tournaments/:id/standings", TournamentController, :standings
        get "/tournaments/:id/entries", TournamentController, :entries
        get "/tournaments/:id/bracket", TournamentController, :bracket
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_optional_auth]

        get "/tournaments/:id", TournamentController, :show

        # Optional auth on purpose: the entries worth having most are from
        # before the client has a token. See ClientLogController.
        get "/client_logs/policy", ClientLogController, :policy
        post "/client_logs", ClientLogController, :create
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        post "/tournaments/:id/join", TournamentController, :join
        delete "/tournaments/:id/join", TournamentController, :leave
        get "/tournaments/:id/my_match", TournamentController, :my_match
      end
    end
  end

  @doc """
  Content reports (`Gamend.Reports`) from a game client. Signed in, unlike
  the website's `/report`: a client always holds at least a device token, and
  an account is what the per-account daily cap counts against.
  """
  defmacro gamend_report_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/reports/kinds", ReportController, :kinds
        post "/reports", ReportController, :create
      end
    end
  end

  defmacro gamend_matchmaking_api_routes do
    quote do
      # Mutations and the caller's own ticket are authenticated. Aggregate queue
      # stats live with the other public stats routes, not here.
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        post "/matchmaking/tickets", MatchmakingController, :create
        post "/matchmaking/tickets/:id/replace", MatchmakingController, :replace
        delete "/matchmaking/tickets", MatchmakingController, :delete
        get "/matchmaking/tickets/me", MatchmakingController, :me
      end
    end
  end

  defmacro gamend_quest_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/me/quests", QuestController, :me
        post "/me/quests/redeem", QuestController, :redeem
        post "/me/quests/:key/claim", QuestController, :claim
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_optional_auth, :list_quests_gate]

        get "/quests", QuestController, :index
        get "/quests/redeemable", QuestController, :redeemable
        get "/quests/user/:user_id", QuestController, :user_quests
      end
    end
  end

  defmacro gamend_group_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/groups/invitations", GroupController, :invitations
        post "/groups/invitations/:invite_id/accept", GroupController, :accept_invite
        post "/groups/invitations/:invite_id/decline", GroupController, :decline_invite
        get "/groups/me", GroupController, :my_groups
        get "/groups/roles", GroupController, :roles
        get "/groups/join_requests/me", GroupController, :my_join_requests
        get "/groups/sent_invitations", GroupController, :sent_invitations
        delete "/groups/sent_invitations/:invite_id", GroupController, :cancel_invite
        get "/groups/invite_links/:token", GroupController, :invite_link_preview
      end

      # Optional auth, because these stay public for public and private groups —
      # but a *hidden* group must not be readable by id. The controller needs a
      # caller to check membership against, and `:api_optional_auth` supplies one
      # when a token is present without demanding it.
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_optional_auth, :list_groups_gate]

        get "/groups/by_slug/:owner/:slug", GroupController, :show_by_slug
        get "/groups/:id", GroupController, :show
        get "/groups/:id/members", GroupController, :members
      end
    end
  end

  defmacro gamend_kv_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/kv/:key", KvController, :show

        # The caller's results (`Gamend.Results`), read under their visibility.
        get "/results", ResultController, :index
        get "/results/:id", ResultController, :show
        get "/results/:id/events", ResultController, :events
      end
    end
  end

  defmacro gamend_account_lobby_api_routes do
    quote do
      # A banned account reads itself (the ban is in the answer) and may delete
      # itself; every other authenticated route refuses it.
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth_while_banned]

        get "/me", MeController, :show
        delete "/me", MeController, :delete
      end

      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        # Before "/lobbies/:id", which would otherwise capture it.
        get "/lobbies/mutes", ChatMuteController, :list_lobby_mutes
        get "/lobbies/:id", LobbyController, :show
        post "/lobbies", LobbyController, :create
        post "/lobbies/quick_join", LobbyController, :quick_join
        patch "/lobbies", LobbyController, :update
        post "/lobbies/state", LobbyController, :set_state
        post "/lobbies/:id/join", LobbyController, :join
        post "/lobbies/:id/replace", LobbyController, :replace
        post "/lobbies/:id/move", LobbyController, :move

        post "/lobbies/:id/ready_check/:check_id/replace",
             ReadyCheckController,
             :replace_lobby_check

        post "/lobbies/leave", LobbyController, :leave
        post "/lobbies/disband", LobbyController, :disband
        post "/lobbies/kick", LobbyController, :kick
        post "/lobbies/mute", ChatMuteController, :mute_lobby
        post "/lobbies/unmute", ChatMuteController, :unmute_lobby
        post "/lobbies/ready_check", ReadyCheckController, :open
        delete "/lobbies/ready_check", ReadyCheckController, :cancel
        get "/me/ready_check", ReadyCheckController, :show
        post "/me/ready_check", ReadyCheckController, :respond
        patch "/me/password", MeController, :update_password
        post "/me/email_code", MeController, :request_email_code
        post "/me/email", MeController, :request_email_change
        # Answers the account's new tokens, which no table keeps. The change
        # revokes the caller's old ones, so a retry is a 401 whatever its key.
        post "/me/email/confirm", MeController, :confirm_email_change,
          private: %{gamend_idempotency: :secret}

        patch "/me/display_name", MeController, :update_display_name
        patch "/me/username", MeController, :update_username
        put "/me/preferences", PreferenceController, :update
        # Not an upload: one of the site's icons, outside the image gate.
        get "/me/avatar/icon", MeController, :avatar_icon
        post "/me/avatar/icon", MeController, :pick_avatar_icon
        get "/me/wallet", EconomyController, :wallet
        get "/me/wallet/ledger", EconomyController, :ledger
        get "/me/inventory", EconomyController, :inventory
        get "/payments/entitlements", PaymentController, :entitlements
        get "/payments/purchases", PaymentController, :purchases
        post "/payments/checkout/steam", PaymentController, :steam_checkout
        post "/payments/steam/finalize", PaymentController, :steam_finalize
        post "/payments/validate/:provider", PaymentController, :validate
        # Linking a provider to the signed-in account; signing in with one is
        # `/api/v1/auth`. The fixed paths are declared before `:provider` ones.
        post "/me/providers/google/id_token", ProviderController, :link_google_id_token
        post "/me/providers/apple/ios", ProviderController, :link_apple_ios
        get "/me/providers/sessions/:session_id", ProviderController, :link_session_status
        post "/me/providers/:provider/authorize", ProviderController, :authorize
        post "/me/providers/:provider", ProviderController, :link
        delete "/me/providers/:provider", ProviderController, :unlink
        post "/me/device", ProviderController, :link_device
        delete "/me/device", ProviderController, :unlink_device
        post "/me/push_tokens", PushTokenController, :create
        get "/me/push_tokens", PushTokenController, :index
        delete "/me/push_tokens/:id", PushTokenController, :delete
      end

      # Avatars are player-supplied images served from public storage, so they
      # are gated separately from the rest of the account routes: a host whose
      # game does not use them should not be left running an unscreened image
      # surface it never asked for.
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth, :user_image_uploads_gate]

        post "/me/avatar/upload_url", MeController, :avatar_upload_url
        post "/me/avatar", MeController, :set_avatar
      end
    end
  end

  defmacro gamend_friend_notification_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        post "/friends", FriendController, :create
        get "/me/friends", FriendController, :index
        get "/me/friend_requests", FriendController, :requests
        get "/me/blocked", FriendController, :blocked
        post "/friends/:id/accept", FriendController, :accept
        post "/friends/:id/reject", FriendController, :reject
        post "/friends/:id/block", FriendController, :block
        post "/friends/:id/unblock", FriendController, :unblock
        get "/me/blacklist", FriendController, :blacklist
        post "/users/:user_id/block", FriendController, :block_user
        post "/users/:user_id/unblock", FriendController, :unblock_user
        delete "/friends/:id", FriendController, :delete
        get "/notifications", NotificationController, :index
        post "/notifications", NotificationController, :create
        delete "/notifications", NotificationController, :delete
        get "/notifications/unread_count", NotificationController, :unread_count
        post "/notifications/read", NotificationController, :mark_read
        post "/notifications/read_all", NotificationController, :mark_all_read
        delete "/notifications/all", NotificationController, :delete_all
        get "/me/notification_settings", NotificationSettingsController, :show
        put "/me/notification_settings", NotificationSettingsController, :update
      end
    end
  end

  defmacro gamend_group_mutation_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        post "/groups", GroupController, :create
        patch "/groups/:id", GroupController, :update
        delete "/groups/:id", GroupController, :delete
        post "/groups/:id/join", GroupController, :join
        post "/groups/:id/leave", GroupController, :leave
        post "/groups/:id/kick", GroupController, :kick
        post "/groups/:id/mute", ChatMuteController, :mute_group
        post "/groups/:id/unmute", ChatMuteController, :unmute_group
        get "/groups/:id/mutes", ChatMuteController, :list_group_mutes
        post "/groups/:id/promote", GroupController, :promote
        post "/groups/:id/demote", GroupController, :demote
        post "/groups/:id/role", GroupController, :set_role
        get "/groups/:id/join_requests", GroupController, :join_requests
        post "/groups/:id/join_requests/:request_id/approve", GroupController, :approve_request
        post "/groups/:id/join_requests/:request_id/reject", GroupController, :reject_request
        delete "/groups/:id/join_requests/:request_id", GroupController, :cancel_request
        get "/groups/:id/invite_link", GroupController, :invite_link
        post "/groups/:id/invite_link", GroupController, :create_invite_link
        delete "/groups/:id/invite_link", GroupController, :delete_invite_link
        get "/groups/:id/invites", GroupController, :group_invites
        post "/groups/invite_links/:token/join", GroupController, :join_by_invite_link
        post "/groups/:id/invite", GroupController, :invite
      end

      # Group icons are the other player-supplied image surface — same gate.
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth, :user_image_uploads_gate]

        post "/groups/:id/icon/upload_url", GroupController, :icon_upload_url
        post "/groups/:id/icon", GroupController, :set_icon
      end
    end
  end

  defmacro gamend_hook_leaderboard_party_api_routes do
    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/hooks", HookController, :index
        # The hook call keeps its `Idempotency-Key` itself, as the socket and
        # WebRTC calls do, so one key is one call on every transport.
        post "/hooks/call", HookController, :invoke, private: %{gamend_idempotency: :own}
        get "/leaderboards/:id/records/me", LeaderboardController, :me
        get "/parties/me", PartyController, :show
        post "/parties", PartyController, :create
        post "/parties/:id/replace", PartyController, :replace

        post "/parties/:id/ready_check/:check_id/replace",
             ReadyCheckController,
             :replace_party_check

        patch "/parties", PartyController, :update
        post "/parties/leave", PartyController, :leave
        post "/parties/disband", PartyController, :disband
        post "/parties/kick", PartyController, :kick
        post "/parties/mute", ChatMuteController, :mute_party
        post "/parties/unmute", ChatMuteController, :unmute_party
        get "/parties/mutes", ChatMuteController, :list_party_mutes
        post "/parties/invite", PartyController, :invite
        post "/parties/invite/cancel", PartyController, :cancel_party_invite
        post "/parties/invite/accept", PartyController, :accept_party_invite
        post "/parties/invite/decline", PartyController, :decline_party_invite
        get "/parties/invitations", PartyController, :list_invitations
        get "/parties/invitations/sent", PartyController, :list_sent_invitations
        post "/parties/create_lobby", PartyController, :create_lobby
        post "/parties/join_lobby/:id", PartyController, :join_lobby
        post "/parties/ready_check", ReadyCheckController, :open_party
        delete "/parties/ready_check", ReadyCheckController, :cancel_party
      end
    end
  end

  defmacro gamend_chat_api_routes(opts \\ []) do
    update = Keyword.get(opts, :update, quote(do: ChatController))

    quote do
      scope "/api/v1", GamendWeb.Api.V1, as: :api_v1 do
        pipe_through [:api, :api_auth]

        get "/chat/messages", ChatController, :index
        get "/chat/messages/:id", ChatController, :show
        post "/chat/messages", ChatController, :send
        patch "/chat/messages/:id", unquote(update), :update
        delete "/chat/messages/:id", ChatController, :delete
        post "/chat/messages/:id/report", ChatController, :report
        post "/chat/read", ChatController, :mark_read
        get "/chat/unread", ChatController, :unread
      end
    end
  end

  defmacro gamend_admin_api_routes do
    quote do
      gamend_admin_kv_leaderboard_api_routes()
      gamend_admin_management_api_routes()
      gamend_admin_chat_quest_api_routes()
    end
  end

  defmacro gamend_admin_kv_leaderboard_api_routes do
    quote do
      scope "/api/v1/admin", GamendWeb.Api.V1.Admin, as: :api_v1_admin do
        pipe_through [:api, :api_auth, :api_admin]

        get "/kv/entries", KvEntryController, :index
        post "/kv/entries", KvEntryController, :create
        patch "/kv/entries/:id", KvEntryController, :update
        delete "/kv/entries/:id", KvEntryController, :delete
        put "/kv", KvController, :upsert
        delete "/kv", KvController, :delete
        post "/leaderboards", LeaderboardController, :create
        patch "/leaderboards/:id", LeaderboardController, :update
        post "/leaderboards/:id/end", LeaderboardController, :end_leaderboard
        post "/leaderboards/:id/icon/upload_url", LeaderboardController, :icon_upload_url
        post "/leaderboards/:id/icon", LeaderboardController, :set_icon
        delete "/leaderboards/:id", LeaderboardController, :delete
        post "/leaderboards/:id/records", LeaderboardRecordController, :create
        patch "/leaderboards/:id/records/:record_id", LeaderboardRecordController, :update
        delete "/leaderboards/:id/records/:record_id", LeaderboardRecordController, :delete

        delete "/leaderboards/:id/records/user/:user_id",
               LeaderboardRecordController,
               :delete_user

        post "/tournaments", TournamentController, :create
        patch "/tournaments/:id", TournamentController, :update
        delete "/tournaments/:id", TournamentController, :delete
        post "/tournaments/:id/icon/upload_url", TournamentController, :icon_upload_url
        post "/tournaments/:id/icon", TournamentController, :set_icon
        post "/tournaments/:id/cancel", TournamentController, :cancel
        post "/tournaments/:id/reopen", TournamentController, :reopen
        post "/tournaments/:id/draw", TournamentController, :draw
        post "/tournaments/:id/finish", TournamentController, :finish
        post "/tournaments/:id/matches/:match_id/resolve", TournamentController, :resolve_match

        get "/matchmaking/tickets", MatchmakingController, :index
        delete "/matchmaking/tickets/:id", MatchmakingController, :delete
        get "/matchmaking/stats", MatchmakingController, :stats
        get "/ready_checks", ReadyCheckController, :index
        delete "/ready_checks/:id", ReadyCheckController, :delete
        get "/ready_checks/stats", ReadyCheckController, :stats
      end
    end
  end

  defmacro gamend_admin_management_api_routes do
    quote do
      scope "/api/v1/admin", GamendWeb.Api.V1.Admin, as: :api_v1_admin do
        pipe_through [:api, :api_auth, :api_admin]

        get "/lobbies", LobbyController, :index
        patch "/lobbies/:id", LobbyController, :update
        delete "/lobbies/:id", LobbyController, :delete
        patch "/users/:id", UserController, :update
        delete "/users/:id", UserController, :delete
        get "/notifications", NotificationController, :index
        post "/notifications", NotificationController, :create
        post "/notifications/announce", NotificationController, :announce
        get "/notifications/sent", NotificationController, :sent
        get "/notifications/sent/:id", NotificationController, :sent_show
        delete "/notifications/:id", NotificationController, :delete
        get "/push/tokens", PushController, :index
        delete "/push/tokens/:id", PushController, :delete
        post "/push/send", PushController, :send
        get "/groups", GroupController, :index
        post "/groups/:id/role", GroupController, :set_role
        patch "/groups/:id", GroupController, :update
        delete "/groups/:id", GroupController, :delete
        get "/sessions", SessionController, :index
        delete "/sessions/:id", SessionController, :delete
        delete "/users/:id/sessions", SessionController, :delete_user_sessions
        get "/bans", BanController, :index
        post "/bans", BanController, :create
        delete "/bans/:id", BanController, :delete
        get "/results", ResultController, :index
        get "/results/:id", ResultController, :show
        get "/results/:id/events", ResultController, :events
        delete "/results/:id", ResultController, :delete
        get "/storage", StorageController, :index
        get "/storage/usage", StorageController, :usage
        delete "/storage", StorageController, :delete
        put "/storage/object", StorageController, :upload
        get "/storage/object", StorageController, :download
        get "/economy/wallets", EconomyController, :wallets
        get "/economy/ledger", EconomyController, :ledger
        post "/economy/grant", EconomyController, :grant
        post "/economy/spend", EconomyController, :spend
        get "/economy/items", EconomyController, :items
        post "/economy/grant_item", EconomyController, :grant_item
        post "/economy/consume_item", EconomyController, :consume_item
        get "/retention", RetentionController, :show
        post "/retention/run", RetentionController, :run
        get "/analytics", AnalyticsController, :show
        get "/analytics/daily", AnalyticsController, :daily
        get "/analytics/snapshot", AnalyticsController, :snapshot
        get "/analytics/economy", AnalyticsController, :economy
        get "/analytics/counts", AnalyticsController, :counts
      end
    end
  end

  defmacro gamend_admin_chat_quest_api_routes do
    quote do
      scope "/api/v1/admin", GamendWeb.Api.V1.Admin, as: :api_v1_admin do
        pipe_through [:api, :api_auth, :api_admin]

        get "/chat", ChatController, :index
        # Literal paths before "/chat/:id", which would otherwise capture them.
        delete "/chat/conversation", ChatController, :delete_conversation
        delete "/chat/filter_words", ChatModerationController, :delete_filter_words_by_lang
        delete "/chat/:id", ChatController, :delete
        get "/chat/reports", ChatModerationController, :list_reports
        post "/chat/reports/:id/resolve", ChatModerationController, :resolve_report
        delete "/chat/reports/:id", ChatModerationController, :delete_report
        get "/chat/filter_words", ChatModerationController, :list_filter_words
        get "/chat/filter_words/languages", ChatModerationController, :filter_languages
        post "/chat/filter_words", ChatModerationController, :create_filter_word
        patch "/chat/filter_words/:id", ChatModerationController, :update_filter_word
        delete "/chat/filter_words/:id", ChatModerationController, :delete_filter_word
        post "/chat/filter_words/import", ChatModerationController, :import_filter_words
        post "/chat/filter_words/test", ChatModerationController, :test_phrase
        get "/quests", QuestController, :index
        post "/quests", QuestController, :create
        patch "/quests/:id", QuestController, :update
        delete "/quests/:id", QuestController, :delete
        post "/quests/:id/icon/upload_url", QuestController, :icon_upload_url
        post "/quests/:id/icon", QuestController, :set_icon
        get "/quests/progress", QuestController, :progress
        post "/quests/grant", QuestController, :grant
        post "/quests/reset", QuestController, :reset
        post "/quests/claim", QuestController, :claim
        get "/quests/:key/funnel", QuestController, :funnel
        get "/quests/:id/codes", QuestController, :codes
        post "/quests/:id/codes", QuestController, :create_code
        post "/quests/:id/codes/generate", QuestController, :generate_codes
        patch "/quest_codes/:id", QuestController, :update_code
      end
    end
  end

  defmacro gamend_api_auth_routes do
    quote do
      scope "/api/v1/auth", GamendWeb do
        pipe_through [:api, :api_guest]

        # Before "/:provider", which would otherwise capture it.
        get "/providers", AuthController, :api_providers
        get "/:provider", AuthController, :api_request
        post "/:provider/callback", AuthController, :api_callback
        post "/apple/ios/callback", AuthController, :api_apple_ios_callback
        post "/google/id_token", AuthController, :api_google_id_token
        get "/session/:session_id", AuthController, :api_session_status
      end
    end
  end

  defmacro gamend_support_routes do
    quote do
      scope "/" do
        pipe_through [:browser, :mailbox_preview_enabled]

        forward "/dev/mailbox", Plug.Swoosh.MailboxPreview
      end

      scope "/" do
        pipe_through [:browser, :require_admin_user]

        live_dashboard "/admin/dashboard", metrics: GamendWeb.Telemetry

        # A report's images are never public (`Gamend.Reports`): only an admin
        # reads them, through here.
        get "/admin/reports/:id/attachments/:index", GamendWeb.AdminReportController, :attachment
        get "/admin/reports/export/:kind", GamendWeb.AdminReportController, :export
        get "/admin/quests/:key/codes/export", GamendWeb.AdminQuestCodeController, :export
        # A POST: it carries the admin's password, typed again.
        post "/admin/settings/export", GamendWeb.AdminSettingsController, :export
      end

      scope "/" do
        # Oban Web needs its own (scoped) CSP for its inline script. Gated on the
        # socket too, not just the HTTP request — our on_mount runs before Oban
        # Web's own Authentication.
        pipe_through [:oban_browser, :require_admin_user]

        oban_dashboard("/admin/oban", on_mount: [{GamendWeb.UserAuth, :require_admin}])
      end

      scope "/" do
        pipe_through [:metrics_auth]

        get "/metrics", PromEx.Plug, prom_ex_module: GamendWeb.PromEx
      end
    end
  end

  @doc """
  Core's admin LiveView routes, optionally extended with host-specific ones.

  The `do` block is spliced into the same `live_session`, so host routes get the
  admin pipeline and `on_mount` chain without the host restating them:

      gamend_admin_live_routes @require_admin_on_mount do
        live "/admin/my_thing", MyThingLive, :index
      end

  It exists so a host that needs one extra admin page does not fork the whole
  list to get it. A fork looks harmless and then silently rots — every core
  admin page added afterwards is missing from that host, with no error, just a
  404 nobody connects to the change that caused it.
  """
  defmacro gamend_admin_live_routes(on_mount, opts \\ []) do
    host_routes = Keyword.get(opts, :do)

    quote do
      scope "/", GamendWeb do
        pipe_through [:browser, :require_admin_user]

        live_session :require_admin,
          on_mount: unquote(on_mount) do
          unquote(host_routes)

          live "/admin", AdminLive.Index, :index
          live "/admin/plugins", AdminLive.Plugins, :index
          live "/admin/theme", AdminLive.Theme, :index
          live "/admin/settings", AdminLive.Settings, :index
          live "/admin/kv", AdminLive.KV, :index
          live "/admin/lobbies", AdminLive.Lobbies, :index
          live "/admin/lobbies/live", LobbyLive.Index, :index
          live "/admin/leaderboards", AdminLive.Leaderboards, :index
          live "/admin/tournaments", AdminLive.Tournaments, :index
          live "/admin/matchmaking", AdminLive.Matchmaking, :index
          live "/admin/users", AdminLive.Users, :index
          live "/admin/sessions", AdminLive.Sessions, :index
          live "/admin/notifications", AdminLive.Notifications, :index
          live "/admin/push", AdminLive.Push, :index
          live "/admin/groups", AdminLive.Groups, :index
          live "/admin/parties", AdminLive.Parties, :index
          live "/admin/blacklist", AdminLive.Blacklist, :index
          live "/admin/friends", AdminLive.Friends, :index
          live "/admin/chat", AdminLive.Chat, :index
          live "/admin/chat/reports", AdminLive.ChatReports, :index
          live "/admin/chat/filter", AdminLive.ChatFilter, :index
          live "/admin/reports", AdminLive.Reports, :index
          live "/admin/quests", AdminLive.Quests, :index
          live "/admin/quests/:key/codes", AdminLive.QuestCodes, :index
          live "/admin/payments", AdminLive.Payments, :index
          live "/admin/translations", AdminLive.Translations, :index
          live "/admin/connections", AdminLive.Connections, :index
          live "/admin/rate_limiting", AdminLive.RateLimiting, :index
          live "/admin/bans", AdminLive.Bans, :index
          live "/admin/logs", AdminLive.Logs, :index
          live "/admin/vitals", AdminLive.Vitals, :index
          live "/admin/results", AdminLive.Results, :index
          live "/admin/results/:id", AdminLive.Results, :show
          live "/admin/geo", AdminLive.Geo, :index
          live "/admin/github", AdminLive.GitHub, :index
          live "/admin/system", AdminLive.System, :index
          live "/admin/retention", AdminLive.Retention, :index
          live "/admin/runtime", AdminLive.Runtime, :index
          live "/admin/storage", AdminLive.Storage, :index
          live "/admin/economy", AdminLive.Economy, :index
          live "/admin/analytics", AdminLive.Analytics, :index
          live "/admin/analytics/features", AdminLive.AnalyticsFeatures, :index
          live "/admin/analytics/time", AdminLive.AnalyticsTime, :index
          live "/admin/analytics/explore", AdminLive.AnalyticsExplore, :index
          live "/admin/analytics/people", AdminLive.AnalyticsPeople, :index
          live "/admin/analytics/counters", AdminLive.AnalyticsCounters, :index
          live "/admin/analytics/economy", AdminLive.AnalyticsEconomy, :index
        end
      end
    end
  end

  @doc """
  `gamend_signed_in_routes/2` in a `live_session` of their own, for a host that
  has not moved them: a link from a public page to one of these loads the page
  and opens a new socket. The session name is fixed, so a host cannot declare a
  second `live_session :require_authenticated_user` of its own.
  """
  defmacro gamend_authenticated_live_routes(on_mount, opts \\ []) do
    quote do
      scope "/", GamendWeb do
        pipe_through :browser

        live_session :require_authenticated_user,
          on_mount: unquote(on_mount) do
          gamend_signed_in_routes(unquote(opts))
        end
      end
    end
  end

  @doc """
  Core's signed-in LiveView routes, for the `do` of
  `gamend_current_user_routes/3`, extendable the same way as the admin ones:

      gamend_current_user_routes on_mount do
        gamend_signed_in_routes(groups: "/users/groups", do: live("/mine", MineLive, :index))
      end

  They share the public pages' `live_session` because a link between two
  sessions loads the page and opens a new socket, and a reader goes between
  these and the public pages all the time (`GamendWeb.LiveNav`). The scope
  pipes through `:require_authenticated_user`, which refuses a request;
  `GamendWeb.UserAuth`'s `:mount_route_scope` reads that off the route and
  refuses a move over the socket.

  `:do` splices host routes into the same scope; `:chat` swaps the chat
  LiveView for a host's own.

  `:groups` is a path for the reader's groups as a page of their own
  (`GamendWeb.UserLive.Groups`, the settings page's Groups tab), for a host
  whose navigation links to them: Forge and Gamend Cloud pass
  `"/users/groups"`. Without it there is no such page; the tab is. With every
  group hidden they link `/groups` (`GamendWeb.GroupsLive`), a visitor's account
  of what a group is, which sends a signed-in reader here. One group is
  `<groups>/<owner>/<slug>` (`Gamend.Groups.full_slug/1`, or its id), a page
  of its own, so Back from it returns to the list in the reader's history
  (2026-11-07: as `?group=`, Back walked past the list, the same path). A
  group's invite link opens `<groups>/join/:token`
  (`GamendWeb.UserLive.GroupJoin`), and `/users/groups/join/:token` without
  one; it comes first, so an owner named `join` is the link's.

  `except:` leaves out `:chat`, `:store`, `:groups` (these pages, the join
  link and the Groups tab) and `:friends` (the Friends tab).
  """
  defmacro gamend_signed_in_routes(opts \\ [], do_block \\ []) do
    opts = Keyword.merge(opts, do_block)
    host_routes = Keyword.get(opts, :do)
    chat = Keyword.get(opts, :chat, quote(do: ChatLive))
    except = except!(opts, [:chat, :store, :groups, :friends])

    groups = if :groups not in except, do: Keyword.get(opts, :groups)

    groups_route =
      if groups do
        quote(do: live(unquote(groups), UserLive.Groups, :index))
      end

    group_route =
      if groups do
        quote(do: live(unquote(groups <> "/*group"), UserLive.Groups, :show))
      end

    join_path = (groups || "/users/groups") <> "/join/:token"

    join_route =
      if :groups not in except do
        quote(do: live(unquote(join_path), UserLive.GroupJoin, :show))
      end

    store_routes =
      if :store not in except do
        quote do
          live "/store", StoreLive.Index, :index
          live "/store/success", StoreLive.Index, :success
          live "/store/cancel", StoreLive.Index, :cancel
        end
      end

    chat_route =
      if :chat not in except do
        quote(do: live("/chat", unquote(chat), :index))
      end

    # A tab has no route of its own to leave out, so `MountedRoutes` reads
    # these from the settings page's route.
    closed_tabs = for key <- except, key in [:friends, :groups], do: Atom.to_string(key)

    quote do
      # Inside a scope that pipes through `:browser` and aliases `GamendWeb`.
      scope "/" do
        pipe_through :require_authenticated_user

        unquote(host_routes)

        live "/users/settings", UserLive.Settings, :edit,
          metadata: %{closed_tabs: unquote(closed_tabs)}

        live "/users/settings/confirm_email/:token", UserLive.Settings, :confirm_email
        live "/suspended", SuspendedLive, :index
        unquote(store_routes)
        live "/notifications", NotificationsLive, :index
        unquote(chat_route)
        unquote(groups_route)
        unquote(join_route)
        unquote(group_route)

        post "/users/update_password", UserSessionController, :update_password
        post "/users/link_provider", UserSessionController, :link_provider
        get "/payments/downloads/:id", PaymentDownloadController, :show
      end
    end
  end

  @doc """
  Core's public LiveView routes, extendable with host-specific ones via `:do`.

  Same reasoning as the admin and authenticated variants: `live_session
  :current_user` can only be declared once, so a host adding one public page
  extends this rather than restating core's list.

  `:extra_pipelines` adds host pipelines on top of `:browser` for the whole
  scope — for a plug a host's public pages need and core's crawlable ones should
  not have, such as `GamendWeb.Plugs.VisitorId`.

  `except:` leaves out `:groups`, `:tournaments`, `:redeem`, `:report` and
  `:play`.
  """
  # `opts` and `do_block` are separate because Elixir appends a `do` block as a
  # final argument: `f(a) do .. end` arrives as arity 2, and `f(a, opt: x) do ..
  # end` as arity 3. Merging them lets a host pass options without restating the
  # block in keyword form.
  defmacro gamend_current_user_routes(on_mount, opts \\ [], do_block \\ []) do
    opts = Keyword.merge(opts, do_block)
    host_routes = Keyword.get(opts, :do)
    docs = Keyword.get(opts, :docs)
    changelog = Keyword.get(opts, :changelog)
    roadmap = Keyword.get(opts, :roadmap)
    blog = Keyword.get(opts, :blog)

    # Pipelines the host wants on these routes on top of `:browser`. The scope
    # is a host's main surface, so a host that needs a plug here — a visitor id
    # to count a free tier against, say — had no way to add one short of
    # forking this macro or widening `:browser` for every crawlable page too.
    extra_pipelines = Keyword.get(opts, :extra_pipelines, [])
    except = except!(opts, [:groups, :tournaments, :redeem, :report, :play])

    groups_routes =
      if :groups not in except do
        quote do
          live "/groups", GroupsLive, :index
          live "/groups/:id", GroupsLive, :show
        end
      end

    redeem_route =
      if :redeem not in except do
        quote(do: live("/redeem", RedeemLive, :index))
      end

    report_route =
      if :report not in except do
        quote(do: live("/report", ReportLive, :index))
      end

    tournaments_routes =
      if :tournaments not in except do
        quote do
          live "/tournaments", TournamentsLive, :index
          # Slug-first for SEO; older editions get a stable 1-based number.
          # A UUID still resolves in the :slug position, so old links keep working.
          live "/tournaments/:slug", TournamentsLive, :show
          live "/tournaments/:slug/brackets/:index", TournamentsLive, :bracket
          live "/tournaments/:slug/:edition", TournamentsLive, :show
          live "/tournaments/:slug/:edition/brackets/:index", TournamentsLive, :bracket
        end
      end

    play_route =
      if :play not in except do
        quote(do: live("/play", PlayLive, :index))
      end

    docs_route =
      if docs do
        quote do
          # `/docs/setup` is listed first so it stays the hub rather than being
          # captured by `:slug`. No guide may be slugged "setup"; one would be
          # unreachable, which `GamendWeb.HostPublicDocs` guards against.
          live "/docs/setup", unquote(docs), :index
          # The offline file (`GamendWeb.DocsLive`), before `:slug` for the
          # same reason.
          get "/docs/download", unquote(docs), :download
          live "/docs/:slug", unquote(docs), :show
        end
      end

    # A host that renders its own changelog/roadmap/blog omits these; the routes
    # are not emitted at all rather than being shadowed by a host route.
    changelog_route =
      if changelog do
        quote(do: live("/changelog", unquote(changelog), :index))
      end

    roadmap_route =
      if roadmap do
        quote(do: live("/roadmap", unquote(roadmap), :index))
      end

    blog_routes =
      if blog do
        quote do
          live "/blog", unquote(blog), :index
          # The feeds before `:slug`, which would otherwise take "rss.xml"
          # for a post and 404 it.
          get "/blog/rss.xml", BlogFeedController, :rss
          get "/blog/atom.xml", BlogFeedController, :atom
          live "/blog/:slug", unquote(blog), :show
        end
      end

    quote do
      scope "/", GamendWeb do
        pipe_through [:browser | unquote(extra_pipelines)]

        live_session :current_user,
          on_mount: unquote(on_mount),
          session: {GamendWeb.LiveHelpers, :client_ip_session, []} do
          unquote(host_routes)

          live "/users/register", UserLive.Registration, :new
          unquote(groups_routes)
          live "/quests", QuestsLive, :index
          unquote(redeem_route)
          unquote(report_route)
          live "/stats", StatsLive, :index
          unquote(tournaments_routes)
          live "/leaderboards", LeaderboardsLive, :index
          live "/leaderboards/:slug/:id", LeaderboardsLive, :show
          live "/leaderboards/:slug", LeaderboardsLive, :show_active
          live "/users/log_in", UserLive.Login, :new
          live "/users/log_in/:token", UserLive.Confirmation, :new
          # Shows the account and confirms on its button, a POST below: a mail
          # scanner that opens every link in an email confirms nothing.
          live "/users/confirm/:token", UserLive.Confirmation, :confirm_email
          unquote(docs_route)
          unquote(changelog_route)
          unquote(roadmap_route)
          unquote(blog_routes)
          live "/auth/success", AuthSuccessLive, :index
          unquote(play_route)
        end

        post "/users/log_in", UserSessionController, :create
        post "/users/confirm", UserSessionController, :confirm
        delete "/users/log_out", UserSessionController, :delete
        # The anonymous account a page made (`UserAuth.ensure_user/1`), written
        # into the session by `app.js`; a LiveView cannot write the cookie.
        post "/users/anonymous_session", AnonymousSessionController, :create
        # A preference the page sets (the theme, the host's own), saved to
        # the account (`Gamend.Accounts.Preferences.put_client/3`).
        put "/preferences", PreferenceController, :update
      end
    end
  end

  @doc """
  Connecting the server's GitHub App (`GamendWeb.GitHubController`): which
  installations a signed-in person may use. Not a login, so it wants a
  signed-in user, on a plain controller scope; `/auth/github` stays
  `gamend_oauth_routes/0`'s. For a host that works on its customers'
  repositories (`Gamend.GitHub`); leave it out otherwise.
  """
  defmacro gamend_github_routes do
    quote do
      scope "/github", GamendWeb do
        pipe_through [:browser, :require_authenticated_user]

        get "/connect", GitHubController, :connect
        get "/callback", GitHubController, :callback
        get "/setup", GitHubController, :setup
      end
    end
  end

  defmacro gamend_oauth_routes do
    quote do
      scope "/auth", GamendWeb do
        pipe_through :oauth_callback

        post "/:provider/callback", AuthController, :callback
        get "/steam/callback", AuthController, :steam_callback
      end

      scope "/auth", GamendWeb do
        pipe_through :browser

        get "/:provider", AuthController, :request
        get "/:provider/callback", AuthController, :callback
      end
    end
  end

  defmacro gamend_configured_page_fallback_routes do
    quote do
      # Unknown API paths must not reach the page catch-all below: that pipes
      # through :browser, and the endpoint skips Plug.Session for /api/v1/*, so
      # fetch_session would raise a 500 where a 404 belongs.
      scope "/api/v1", GamendWeb do
        pipe_through :api

        match :*, "/*path", Api.V1.NotFoundController, :not_found
      end

      scope "/", GamendWeb do
        pipe_through :browser

        get "/*path", PageController, :configured_page
      end
    end
  end
end
