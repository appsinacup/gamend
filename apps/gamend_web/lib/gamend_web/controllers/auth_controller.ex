defmodule GamendWeb.AuthController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  # Before Ueberauth, so a disabled Steam is 404'd ahead of its request phase.
  plug :ensure_provider_enabled

  # Before Ueberauth too: its request phase halts, so nothing after it runs.
  plug :stash_steam_session

  # Only use Ueberauth for Steam (OpenID), other providers use custom implementation
  plug :run_steam

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias Gamend.OAuth.Providers
  alias Gamend.OAuthSessions
  alias GamendWeb.Auth.EmailCode
  alias GamendWeb.Auth.OAuthExchange
  alias GamendWeb.Auth.Tokens
  alias GamendWeb.Schemas
  alias GamendWeb.UserAuth

  require GamendWeb.Auth.AuthError, as: AuthError
  require Gamend.OAuth.AuthProvider, as: AuthProvider
  require Gamend.OAuth.SessionStatus, as: SessionStatus

  @email_scope "email"

  @browser_state_prefix "browser:"

  @steam_session_key "steam_oauth_session_id"

  # The player's side of a browser flow: a callback whose state is not the one
  # this browser was given (a stale tab, the Back button, a second click), or a
  # session that aged out. They are sent to sign in again; nothing is broken
  # on the server, so these are warnings and the rest errors.
  @oauth_csrf_failed "csrf_validation_failed"
  @oauth_session_expired "oauth_session_expired"
  @browser_oauth_player_side [@oauth_csrf_failed, @oauth_session_expired]

  @provider_atom %{
    "discord" => :discord,
    "google" => :google,
    "apple" => :apple,
    "facebook" => :facebook,
    "github" => :github,
    "steam" => :steam
  }

  # 404s every provider-specific action for a provider that is disabled or
  # unknown, so a switched-off provider looks like it does not exist. Actions
  # without a :provider param derive it from what they verify.
  defp ensure_provider_enabled(conn, _opts) do
    provider =
      case Phoenix.Controller.action_name(conn) do
        :api_apple_ios_callback -> :apple
        :api_google_id_token -> :google
        _action -> @provider_atom[conn.params["provider"]]
      end

    cond do
      is_nil(conn.params["provider"]) and provider == nil -> conn
      Providers.enabled?(provider) -> conn
      true -> raise GamendWeb.NotFoundError
    end
  end

  # The polled Steam flow (`OAuthExchange.start_session/2`) opens
  # `/auth/steam?session_id=…`, so Ueberauth's request phase runs in the
  # browser that signs in and sets its signed state cookie there: a Steam URL
  # built by hand never had that cookie, and its callback always failed
  # Ueberauth's state check. OpenID 2.0 has no `state` of its own and
  # Ueberauth's rides in `return_to`, so the session id waits in the Plug
  # session for the callback (`pop_steam_session/1`). A plain browser sign-in
  # clears it, so a game's flow left unfinished cannot complete a later one.
  defp stash_steam_session(conn, _opts) do
    case {Phoenix.Controller.action_name(conn), conn.params} do
      {:request, %{"provider" => AuthProvider.steam(), "session_id" => session_id}}
      when is_binary(session_id) and session_id != "" ->
        put_session(conn, @steam_session_key, session_id)

      {:request, %{"provider" => AuthProvider.steam()}} ->
        delete_session(conn, @steam_session_key)

      _other ->
        conn
    end
  end

  # Steam's answer is good for one site, named by its `openid.return_to`, and
  # the strategy compares that with our callback URL. Left to itself Ueberauth
  # builds the URL from the `Host` header, which the caller writes, so it is
  # set here from the names this server was given.
  defp run_steam(conn, _opts) do
    callback_url = OAuthExchange.steam_callback_url(conn.host)

    routes =
      for {route, {strategy, phase, options}} <- Ueberauth.routes(providers: [:steam]) do
        {route,
         {strategy, phase, %{options | callback_url: options.callback_url || callback_url}}}
      end

    Ueberauth.call(conn, routes)
  end

  defp pop_steam_session(conn) do
    {delete_session(conn, @steam_session_key), get_session(conn, @steam_session_key)}
  end

  # ── Browser OAuth CSRF helpers ──────────────────────────────────────────

  # Generate a random state nonce and persist it server-side.
  #
  # Do not validate browser OAuth with Plug session cookies here. Apple uses
  # response_mode=form_post, so its callback is a cross-site POST. With
  # SameSite=Lax cookies, browsers can omit the session cookie on that POST,
  # which makes session-backed state validation fail even when Apple auth
  # succeeded. Server-side OAuthSession state is the source of truth.
  defp put_oauth_state(conn, provider) do
    nonce = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
    state = @browser_state_prefix <> nonce
    {conn, approved_for} = EmailCode.pop_link_approval(conn, provider)
    data = conn |> browser_oauth_state_data() |> Map.put(:link_approved_for, approved_for)

    {:ok, _session} =
      OAuthSessions.create_session(state, %{
        provider: provider,
        status: SessionStatus.pending(),
        data: data
      })

    {conn, state}
  end

  # When the caller signed in goes along: linking may ask how long ago that was
  # (`Accounts.check_account_change/2`), and the scope is rebuilt from this row.
  defp browser_oauth_state_data(%{assigns: %{current_scope: %Scope{} = scope}}) do
    at = scope.authenticated_at && DateTime.to_unix(scope.authenticated_at)
    %{browser: true, link_user_id: scope.user_id, link_signed_in_at: at}
  end

  defp browser_oauth_state_data(_conn), do: %{browser: true}

  # Classify an OAuth callback as :browser, :api, or :csrf_error.
  #
  # Returns:
  #   {:browser, conn}           — validated browser state nonce
  #   {:api, session_id}         — valid OAuthSession for API polling flow
  #   {:csrf_error, conn}        — browser nonce mismatch or missing
  defp dispatch_oauth_state(conn, state) do
    case state do
      nil ->
        # No state at all — could be a very old client. Reject for safety.
        {:csrf_error, conn}

      @browser_state_prefix <> _nonce = browser_state ->
        dispatch_browser_oauth_state(conn, browser_state)

      session_id ->
        # Not a browser state — must be an API OAuthSession that is still
        # pending, was started for this provider, and has not aged out.
        #
        # Accepting any row in any status let a started flow stay redeemable
        # indefinitely: an attacker could begin the API flow, send the
        # authorization URL to someone else, and collect that person's tokens
        # from their own session id long afterwards.
        case OAuthSessions.get_pending_session(session_id, provider_of(conn)) do
          nil -> {:csrf_error, conn}
          _session -> {:api, session_id}
        end
    end
  end

  # The provider named in the callback path, used to reject a state issued for
  # a different one.
  defp provider_of(%{params: %{"provider" => provider}}) when is_binary(provider), do: provider
  defp provider_of(_conn), do: nil

  defp dispatch_browser_oauth_state(conn, browser_state) do
    case OAuthSessions.get_pending_session(browser_state, provider_of(conn)) do
      %{} = session ->
        # Consume state once. Do not fall back to Plug session cookies for browser
        # OAuth: Apple form_post callbacks can legitimately arrive without them.
        _ = OAuthSessions.update_session(browser_state, %{status: SessionStatus.completed()})

        conn =
          conn
          |> maybe_restore_browser_link_scope(session)
          |> assign(:link_approved_for, approved_for(session))

        {:browser, conn}

      nil ->
        # Not acceptable — but distinguish a state that was already redeemed
        # from one that never existed. Pressing back after signing in,
        # refreshing the callback, or a link prefetcher touching the URL all
        # produce a redeemed state, and single-use state working exactly as
        # designed is not a CSRF failure; reporting it as one buries the real
        # thing. An expired or provider-mismatched state is a genuine reject.
        case OAuthSessions.get_session(browser_state) do
          %{status: status} when status != SessionStatus.pending() -> {:state_replayed, conn}
          _ -> {:csrf_error, conn}
        end
    end
  end

  # Carried by the state row, not the cookie: Apple's callback has no cookie.
  defp approved_for(%{data: %{} = data}),
    do: Map.get(data, "link_approved_for") || Map.get(data, :link_approved_for)

  defp maybe_restore_browser_link_scope(conn, %{data: %{} = data}) do
    case Map.get(data, "link_user_id") || Map.get(data, :link_user_id) do
      user_id when is_binary(user_id) ->
        case Accounts.get_user(user_id) do
          %User{} = user ->
            user = %{user | authenticated_at: signed_in_at(data)}

            conn
            |> assign(:browser_scope, conn.assigns[:current_scope])
            |> assign(:current_scope, Scope.for_user(user))

          _ ->
            conn
        end

      _ ->
        conn
    end
  end

  defp signed_in_at(data) do
    case Map.get(data, "link_signed_in_at") || Map.get(data, :link_signed_in_at) do
      at when is_integer(at) -> DateTime.from_unix!(at)
      _ -> nil
    end
  end

  # The API polling flow's callback: the provider sent the player back with
  # `state` = an OAuth session id. A session started by
  # `POST /api/v1/me/providers/:provider/authorize` carries `link_user_id` and
  # links; one started by `GET /api/v1/auth/:provider` signs in. What the
  # client started decides, never whether a token happened to be sent.
  defp handle_session_oauth_callback(conn, session_id, user_params, provider) do
    config = OAuthExchange.provider!(provider)
    session = OAuthSessions.get_session(session_id)

    outcome =
      case session && (session.data["link_user_id"] || session.data[:link_user_id]) do
        link_user_id when is_binary(link_user_id) ->
          link_session_outcome(link_user_id, user_params, provider, config)

        _ ->
          sign_in_session_outcome(user_params, config, session_guest(session))
      end

    OAuthSessions.create_session(session_id, outcome)
    redirect(conn, to: ~p"/auth/success?session_id=#{session_id}")
  end

  defp link_session_outcome(link_user_id, user_params, provider, config) do
    case Accounts.get_user(link_user_id) do
      %User{} = user ->
        case Accounts.link_account(user, user_params, config.id_field, config.changeset) do
          {:ok, _updated_user} ->
            %{
              status: SessionStatus.completed(),
              data: %{link_user_id: link_user_id, provider: provider}
            }

          {:error, {:conflict, _other_user}} ->
            session_error(
              AuthError.provider_already_linked(),
              "This provider is already linked to another account",
              %{link_user_id: link_user_id, provider: provider}
            )

          {:error, :email_not_confirmed} ->
            session_error(
              "email_not_confirmed",
              "The account's email must be confirmed first",
              %{link_user_id: link_user_id, provider: provider}
            )

          {:error, _changeset} ->
            session_error("link_failed", "The provider could not be linked", %{
              link_user_id: link_user_id,
              provider: provider
            })
        end

      nil ->
        session_error(AuthError.user_not_found(), "The user to link to was not found", %{
          link_user_id: link_user_id,
          provider: provider
        })
    end
  end

  # The guest whose client started the sign-in (`api_request/2`), merged
  # into the account the provider signs in to.
  defp sign_in_session_outcome(user_params, config, guest) do
    case config.finder.(user_params) do
      {:ok, user} ->
        case Tokens.refusal(user) do
          nil ->
            UserAuth.merge_guest(guest, user)
            %{status: SessionStatus.completed(), data: Tokens.sign_in(user)}

          {_status, code, message} ->
            session_error(code, message)
        end

      {:error, _changeset} ->
        session_error("sign_in_failed", "The account could not be created")
    end
  end

  defp session_guest(session) do
    case session && (session.data["guest_user_id"] || session.data[:guest_user_id]) do
      id when is_binary(id) -> Accounts.get_user(id)
      _none -> nil
    end
  end

  defp session_error(code, message, data \\ %{}) do
    %{status: SessionStatus.error(), data: Map.merge(data, %{error: code, message: message})}
  end

  # A provider sign-in over the API: find or create the account, answer the
  # same `Session` as email and device login.
  defp sign_in_api(conn, provider, user_params) do
    config = OAuthExchange.provider!(provider)

    case config.finder.(user_params) do
      {:ok, user} ->
        case Tokens.refusal(user) do
          nil ->
            UserAuth.merge_guest(conn.assigns[:guest], user)
            reply_data(conn, Tokens.sign_in(user))

          {status, code, message} ->
            reply_error(conn, status, code, message)
        end

      {:error, changeset} ->
        unprocessable(conn, changeset)
    end
  end

  # An already-redeemed callback. The reader is almost always signed in
  # already — they pressed back — so this is worth one info line, not an error
  # and not a failure flash claiming their sign-in did not work.
  defp browser_oauth_replay_redirect(conn, provider) do
    require Logger

    Logger.info("#{String.capitalize(provider)} OAuth callback replayed (state already redeemed)")

    redirect(conn, to: ~p"/users/log_in")
  end

  # The browser started a polled Steam flow whose session is no longer
  # pending: redeemed already (a replay, as `dispatch_browser_oauth_state/2`
  # reads it), or never there and aged out.
  defp steam_session_gone(conn, session_id) do
    case OAuthSessions.get_session(session_id) do
      %{status: status} when status != SessionStatus.pending() ->
        browser_oauth_replay_redirect(conn, AuthProvider.steam())

      _ ->
        browser_oauth_error_redirect(conn, AuthProvider.steam(), @oauth_session_expired)
    end
  end

  # Show a helpful dev-mode flash for browser flows when exchanges fail
  defp browser_oauth_error_redirect(conn, provider, error) do
    # Log the error at controller level as well
    require Logger

    level = if error in @browser_oauth_player_side, do: :warning, else: :error

    Logger.log(
      level,
      "#{String.capitalize(provider)} OAuth exchange failed (controller): #{inspect(error)}"
    )

    msg =
      if dev_env?() do
        "Failed to authenticate with #{String.capitalize(provider)}: #{inspect(error)}"
      else
        "Failed to authenticate with #{String.capitalize(provider)}."
      end

    conn
    |> put_flash(:error, msg)
    |> redirect(to: ~p"/users/log_in")
  end

  defp sign_in_guest_to_existing(conn, existing, config) do
    if Accounts.user_activated?(existing) do
      conn
      |> put_flash(:info, gettext("Success."))
      |> UserAuth.log_in_user(existing)
    else
      require Logger
      Logger.warning("#{config.label} already linked to another user id=#{existing.id}")

      conn
      |> put_flash(:error, gettext("Failed"))
      |> redirect(to: ~p"/users/settings")
    end
  end

  defp handle_browser_oauth_callback(conn, provider, user_params) do
    config = OAuthExchange.provider!(provider)

    current_user = Scope.user(conn.assigns[:current_scope])

    # A provider the account signs in with already is no new way in: it is
    # signing in again, as the sign-in page asks of an old session.
    if is_nil(current_user) or linked?(current_user, user_params, config) do
      conn |> browser_scope() |> sign_in_with_provider(user_params, config)
    else
      guest? = User.anonymous?(current_user)

      case link_if_approved(conn, current_user, user_params, config) do
        {:ok, _user} ->
          conn
          |> put_flash(:info, gettext("Success."))
          |> redirect(to: ~p"/users/settings")

        # A guest (anonymous account) whose provider identity already has an
        # account is signing in to it, not linking: that account stays as it
        # is and `log_in_user/3` deletes the guest one.
        {:error, {:conflict, other_user}} when guest? ->
          sign_in_guest_to_existing(conn, other_user, config)

        {:error, {:conflict, other_user}} ->
          require Logger
          Logger.warning("#{config.label} already linked to another user id=#{other_user.id}")

          # The conflict is recorded in the session, not in the URL.
          #
          # As a `?conflict_user_id=` parameter the settings page would render
          # a delete button straight from it, so any signed-in user could
          # name any account and delete it, provided it had no password
          # (which is every device and OAuth-only account).
          # Only this branch has actually proven the caller controls the
          # provider identity the other account claims, so only this branch
          # may authorise anything.
          conn
          |> put_flash(:error, gettext("Failed"))
          |> put_session(:oauth_link_conflict, %{
            "provider" => provider,
            "user_id" => other_user.id,
            "at" => System.system_time(:second)
          })
          |> redirect(to: ~p"/users/settings")

        {:error, reason}
        when reason in [
               :email_code_required,
               :email_not_confirmed,
               :recent_sign_in_required
             ] ->
          EmailCode.refuse_change(conn, reason)

        {:error, changeset} ->
          require Logger
          Logger.error("Failed to link #{config.label}: #{inspect(changeset.errors)}")

          conn
          |> put_flash(:error, gettext("Failed"))
          |> redirect(to: ~p"/users/settings")
      end
    end
  end

  # The scope of the session this browser holds now, which another account may
  # have signed in to since the flow started: `log_in_user/3` replaces that
  # one's session, and merges it when it is a guest's.
  defp browser_scope(%{assigns: %{browser_scope: scope}} = conn),
    do: assign(conn, :current_scope, scope)

  defp browser_scope(conn), do: conn

  defp sign_in_with_provider(conn, user_params, config) do
    case config.finder.(user_params) do
      {:ok, user} ->
        if Accounts.user_activated?(user) do
          conn
          |> put_flash(:info, gettext("Success."))
          |> UserAuth.log_in_user(user)
        else
          conn
          |> put_flash(
            :error,
            gettext("Your account is pending activation.")
          )
          |> redirect(to: ~p"/users/log_in")
        end

      {:error, changeset} ->
        require Logger

        Logger.error("Failed to create user from #{config.label}: #{inspect(changeset.errors)}")

        conn
        |> put_flash(:error, gettext("Failed"))
        |> redirect(to: ~p"/users/log_in")
    end
  end

  # Asked at the link and not where the flow starts: a flow started signed out
  # comes back to whatever account the browser holds by then.
  defp link_if_approved(conn, user, user_params, config) do
    approved =
      if conn.assigns[:link_approved_for] == user.id,
        do: :ok,
        else: Accounts.check_account_change(user, nil)

    with :ok <- approved,
         do: Accounts.link_account(user, user_params, config.id_field, config.changeset)
  end

  defp linked?(user, user_params, config) do
    id = Map.get(user, config.id_field)
    is_binary(id) and id == Map.get(user_params, config.id_field)
  end

  defp dev_env? do
    Application.get_env(:gamend_web, :environment, :prod) == :dev
  end

  # Browser OAuth request - redirects to provider
  operation(:request,
    operation_id: "oauth_request_browser",
    summary: "Browser OAuth request",
    description: "Initiate a browser OAuth flow and redirect the user to the provider",
    tags: ["Authentication"],
    parameters: [
      provider: [
        in: :path,
        name: :provider,
        schema: %OpenApiSpex.Schema{
          type: :string,
          enum: AuthProvider.all()
        },
        required: true
      ]
    ],
    responses: [
      found: {"Redirect to provider", "text/html", %OpenApiSpex.Schema{type: :string}}
    ]
  )

  def request(conn, %{"provider" => AuthProvider.discord()}) do
    client_id = Gamend.Settings.get(Gamend.OAuth.Providers, :discord_client_id)

    base = GamendWeb.endpoint().url()
    redirect_uri = "#{base}/auth/discord/callback"
    scope = "identify email"
    {conn, state} = put_oauth_state(conn, AuthProvider.discord())

    url =
      "https://discord.com/oauth2/authorize?client_id=#{client_id}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&response_type=code&scope=#{URI.encode_www_form(scope)}&state=#{URI.encode_www_form(state)}"

    redirect(conn, external: url)
  end

  # steam_callback helper is defined with the other callbacks below

  # Steam callback handlers live alongside other provider callbacks below

  def request(conn, %{"provider" => AuthProvider.google()}) do
    client_id = Gamend.Settings.get(Gamend.OAuth.Providers, :google_client_id)

    base = GamendWeb.endpoint().url()
    redirect_uri = "#{base}/auth/google/callback"
    scope = "email profile"
    {conn, state} = put_oauth_state(conn, AuthProvider.google())

    url =
      "https://accounts.google.com/o/oauth2/v2/auth?client_id=#{client_id}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&response_type=code&scope=#{URI.encode_www_form(scope)}&access_type=offline&state=#{URI.encode_www_form(state)}"

    redirect(conn, external: url)
  end

  def request(conn, %{"provider" => AuthProvider.facebook()}) do
    client_id = Gamend.Settings.get(Gamend.OAuth.Providers, :facebook_client_id)

    base = GamendWeb.endpoint().url()
    redirect_uri = "#{base}/auth/facebook/callback"
    scope = @email_scope
    {conn, state} = put_oauth_state(conn, AuthProvider.facebook())

    url =
      "https://www.facebook.com/v18.0/dialog/oauth?client_id=#{client_id}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&response_type=code&scope=#{URI.encode_www_form(scope)}&state=#{URI.encode_www_form(state)}"

    redirect(conn, external: url)
  end

  # No scope: a GitHub App ignores it, its permissions are set on the App.
  def request(conn, %{"provider" => AuthProvider.github()}) do
    client_id = Gamend.Settings.get(Gamend.OAuth.Providers, :github_client_id)

    base = GamendWeb.endpoint().url()
    redirect_uri = "#{base}/auth/github/callback"
    {conn, state} = put_oauth_state(conn, AuthProvider.github())

    url =
      "https://github.com/login/oauth/authorize?client_id=#{client_id}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&state=#{URI.encode_www_form(state)}"

    redirect(conn, external: url)
  end

  def request(conn, %{"provider" => AuthProvider.apple()}) do
    cfg = Application.get_env(:ueberauth, Ueberauth.Strategy.Apple.OAuth, [])
    client_id = Gamend.Settings.get(Gamend.OAuth.Providers, :apple_client_id)

    base = GamendWeb.endpoint().url()
    redirect_uri = cfg[:redirect_uri] || "#{base}/auth/apple/callback"
    scope = "name email"
    {conn, state} = put_oauth_state(conn, AuthProvider.apple())

    url =
      "https://appleid.apple.com/auth/authorize?client_id=#{client_id}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&response_type=code&response_mode=form_post&scope=#{URI.encode_www_form(scope)}&state=#{URI.encode_www_form(state)}"

    redirect(conn, external: url)
  end

  # helper route used for Steam callback routing - delegates into the
  # unified `callback/2` handler by injecting the `provider` param.
  operation(:steam_callback,
    operation_id: "oauth_callback_steam",
    summary: "Steam callback (browser OpenID helper)",
    description:
      "Helper route used for Steam OpenID callbacks. Delegates to `callback/2` with provider=steam.",
    tags: ["Authentication"],
    parameters: [
      state: [
        in: :query,
        name: :state,
        schema: %OpenApiSpex.Schema{type: :string},
        required: false
      ]
    ],
    responses: [
      found: {"Redirect or success page", "text/html", %OpenApiSpex.Schema{type: :string}},
      bad_request: {"Bad request", "text/html", %OpenApiSpex.Schema{type: :string}}
    ]
  )

  def steam_callback(conn, params) do
    callback(conn, Map.put(params, "provider", AuthProvider.steam()))
  end

  operation(:callback,
    operation_id: "oauth_callback_browser",
    summary: "Browser OAuth callback",
    description:
      "Handles provider callback for browser OAuth flows (redirects or shows messages)",
    tags: ["Authentication"],
    parameters: [
      provider: [
        in: :path,
        name: :provider,
        schema: %OpenApiSpex.Schema{type: :string},
        required: true
      ],
      code: [
        in: :query,
        name: :code,
        schema: %OpenApiSpex.Schema{type: :string},
        required: false
      ],
      state: [
        in: :query,
        name: :state,
        schema: %OpenApiSpex.Schema{type: :string},
        required: false
      ]
    ],
    responses: [
      found: {"Redirect or success page", "text/html", %OpenApiSpex.Schema{type: :string}},
      bad_request: {"Bad request", "text/html", %OpenApiSpex.Schema{type: :string}}
    ]
  )

  # Unified OAuth callback - handles both browser and API flows
  # API flows include a 'state' parameter with session_id
  # Browser flows don't have state
  def callback(conn, %{"provider" => provider, "code" => code} = params)
      when provider in [
             AuthProvider.discord(),
             AuthProvider.google(),
             AuthProvider.facebook(),
             AuthProvider.github(),
             AuthProvider.apple()
           ] do
    # The state is checked before the code is traded: a provider's code works
    # once, so a replayed callback (back, refresh, a prefetcher) traded again
    # gets `invalid_grant` and logged an error for a sign-in that worked. A
    # forged state spends no code either.
    case dispatch_oauth_state(conn, params["state"]) do
      {:browser, conn} ->
        case OAuthExchange.exchange_code(provider, code) do
          {:ok, user_params} -> handle_browser_oauth_callback(conn, provider, user_params)
          {:error, error} -> browser_oauth_error_redirect(conn, provider, error)
        end

      {:api, session_id} ->
        case OAuthExchange.exchange_code(provider, code) do
          {:ok, user_params} ->
            handle_session_oauth_callback(conn, session_id, user_params, provider)

          {:error, _error} ->
            Gamend.OAuthSessions.create_session(
              session_id,
              session_error(
                AuthError.authentication_failed(),
                "The provider did not sign the player in"
              )
            )

            redirect(conn, to: ~p"/auth/success?session_id=#{session_id}")
        end

      {:state_replayed, conn} ->
        browser_oauth_replay_redirect(conn, provider)

      {:csrf_error, conn} ->
        browser_oauth_error_redirect(conn, provider, @oauth_csrf_failed)
    end
  end

  def callback(
        %Plug.Conn{assigns: %{ueberauth_auth: auth}} = conn,
        %{"provider" => AuthProvider.steam()}
      ) do
    uid = to_string(auth.uid)
    info = auth.info || %{}
    extra = Map.get(auth, :extra) || %{}
    raw_info = Map.get(extra, :raw_info) || %{}
    raw_user = Map.get(raw_info, :user) || %{}

    # The persona, a name chosen for being seen. Never `info.name` or `realname`,
    # which are the player's legal name (`OAuthExchange.user_params/2`).
    display_name = Map.get(info, :nickname) || Map.get(raw_user, :personaname)

    urls = Map.get(info, :urls, %{})
    profile_url = Map.get(urls, :profile) || Map.get(info, :image)

    user_params = %{
      steam_id: uid,
      display_name: display_name,
      profile_url: profile_url
    }

    case pop_steam_session(conn) do
      {conn, nil} ->
        {conn, approved_for} = EmailCode.pop_link_approval(conn, AuthProvider.steam())

        conn
        |> assign(:link_approved_for, approved_for)
        |> handle_browser_oauth_callback(AuthProvider.steam(), user_params)

      {conn, session_id} ->
        # Only a pending Steam session, as `dispatch_oauth_state/2` requires
        # for the other providers: a finished one redeemed again would hand
        # this player's tokens to whoever started it.
        case OAuthSessions.get_pending_session(session_id, AuthProvider.steam()) do
          nil -> steam_session_gone(conn, session_id)
          _ -> handle_session_oauth_callback(conn, session_id, user_params, AuthProvider.steam())
        end
    end
  end

  def callback(
        %Plug.Conn{assigns: %{ueberauth_failure: failure}} = conn,
        %{"provider" => AuthProvider.steam()}
      ) do
    case pop_steam_session(conn) do
      {conn, nil} ->
        browser_oauth_error_redirect(conn, AuthProvider.steam(), failure)

      {conn, session_id} ->
        case OAuthSessions.get_pending_session(session_id, AuthProvider.steam()) do
          nil ->
            browser_oauth_error_redirect(conn, AuthProvider.steam(), failure)

          _ ->
            Gamend.OAuthSessions.create_session(
              session_id,
              session_error(
                AuthError.authentication_failed(),
                "The provider did not sign the player in"
              )
            )

            redirect(conn, to: ~p"/auth/success?session_id=#{session_id}")
        end
    end
  end

  # Catch-all for missing code or unsupported providers. A warning, not an
  # error: this is a reloaded or bookmarked callback URL, or a crawler
  # following one — the user's dead end, not a fault here, and it must not
  # count as one on the admin Logs page.
  def callback(conn, params) do
    require Logger

    Logger.warning(
      "OAuth callback with invalid params. Provider: #{params["provider"]}, Params: #{inspect(params)}"
    )

    conn
    |> put_flash(:error, gettext("Failed"))
    |> redirect(to: ~p"/users/log_in")
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, gettext("Success."))
    |> UserAuth.log_out_user()
  end

  # API sign-in through a provider. Every one of these signs in: a bearer
  # token on the request is ignored. Linking a provider to the signed-in
  # account is `GamendWeb.Api.V1.ProviderController`, under `/api/v1/me`.

  @provider_path_param [
    in: :path,
    name: :provider,
    schema: %OpenApiSpex.Schema{
      type: :string,
      enum: ["discord", "apple", "google", "facebook", "github", "steam"]
    },
    description: "OAuth provider",
    required: true,
    example: "discord"
  ]

  operation(:api_request,
    operation_id: "oauth_request",
    summary: "Start a provider sign-in",
    description:
      "Answers the provider page to open and a session to poll with " <>
        "`GET /api/v1/auth/session/{session_id}` until the player finishes there. " <>
        "Always a sign-in; to link a provider to the signed-in account, " <>
        "`POST /api/v1/me/providers/{provider}/authorize`. Started with a guest's access " <>
        "token, what the guest did is merged into the account it signs in to, found or " <>
        "made, and the guest deleted, as the website's sign-in does.",
    tags: ["Authentication"],
    parameters: [provider: @provider_path_param],
    responses: [
      ok: {"OAuth URL", "application/json", Schemas.OAuthAuthorizationResponse},
      not_found: Schemas.error("Unknown or disabled provider")
    ]
  )

  def api_request(conn, %{"provider" => provider}) do
    data =
      case conn.assigns[:guest] do
        %User{id: id} -> %{guest_user_id: id}
        nil -> %{}
      end

    reply_data(conn, OAuthExchange.start_session(provider, data))
  end

  operation(:api_callback,
    operation_id: "oauth_api_callback",
    summary: "Sign in with a provider code",
    description:
      "Exchanges an authorization code (or, for Steam, a session ticket from " <>
        "`ISteamUser::GetAuthTicketForWebApi`) and signs in, finding or creating the " <>
        "account: the same `Session` as email and device login. Always a sign-in; to " <>
        "link a provider to the signed-in account, `POST /api/v1/me/providers/{provider}`.",
    tags: ["Authentication"],
    parameters: [provider: @provider_path_param],
    request_body: {
      "Provider code",
      "application/json",
      %OpenApiSpex.Schema{
        type: :object,
        required: [:code],
        properties: %{
          code: %OpenApiSpex.Schema{
            type: :string,
            description:
              "Authorization code; for Steam, a Steam auth ticket (hex), never a Steam id"
          }
        }
      }
    },
    responses: [
      ok: {"Signed in", "application/json", Schemas.SessionResponse},
      bad_request: Schemas.error("Missing code, or the provider refused it"),
      forbidden: Schemas.error("Account awaiting activation, or scheduled for deletion"),
      not_found: Schemas.error("Unknown or disabled provider"),
      unprocessable_entity: Schemas.error("The account could not be created")
    ]
  )

  def api_callback(conn, %{"provider" => provider} = params) do
    case OAuthExchange.code_params(provider, params["code"]) do
      {:ok, user_params} -> sign_in_api(conn, provider, user_params)
      {:error, reason} -> OAuthExchange.reply_refused(conn, reason)
    end
  end

  operation(:api_google_id_token,
    operation_id: "oauth_google_id_token",
    summary: "Sign in with a Google ID token",
    description:
      "Verifies a Google OpenID Connect `id_token` (Android Credential Manager, One Tap) " <>
        "and signs in. Always a sign-in; linking is " <>
        "`POST /api/v1/me/providers/google/id_token`.",
    tags: ["Authentication"],
    request_body: {
      "Google ID token",
      "application/json",
      %OpenApiSpex.Schema{
        type: :object,
        required: [:id_token],
        properties: %{
          id_token: %OpenApiSpex.Schema{
            type: :string,
            description:
              "Google OpenID Connect id_token JWT. Its audience must be GAMEND_OAUTH_GOOGLE_WEB_CLIENT_ID or GAMEND_OAUTH_GOOGLE_CLIENT_ID."
          }
        }
      }
    },
    responses: [
      ok: {"Signed in", "application/json", Schemas.SessionResponse},
      bad_request: Schemas.error("Missing or invalid token"),
      forbidden: Schemas.error("Account awaiting activation, or scheduled for deletion"),
      unprocessable_entity: Schemas.error("The account could not be created"),
      service_unavailable: Schemas.error("Google sign-in not configured")
    ]
  )

  def api_google_id_token(conn, params) do
    case OAuthExchange.google_params(params["id_token"]) do
      {:ok, user_params} -> sign_in_api(conn, AuthProvider.google(), user_params)
      {:error, reason} -> OAuthExchange.reply_refused(conn, reason)
    end
  end

  operation(:api_apple_ios_callback,
    operation_id: "oauth_callback_api_apple_ios",
    summary: "Sign in with Apple (native iOS)",
    description:
      "Exchanges a native iOS Sign in with Apple authorization code, issued to " <>
        "APPLE_IOS_CLIENT_ID, and signs in. Always a sign-in; linking is " <>
        "`POST /api/v1/me/providers/apple/ios`.",
    tags: ["Authentication"],
    request_body: {
      "Apple authorization code",
      "application/json",
      %OpenApiSpex.Schema{
        type: :object,
        required: [:code],
        properties: %{
          code: %OpenApiSpex.Schema{
            type: :string,
            description: "Apple authorization code from the native Sign in with Apple flow"
          },
          given_name: %OpenApiSpex.Schema{
            type: :string,
            description: "Ignored: a legal name is not kept"
          },
          family_name: %OpenApiSpex.Schema{type: :string, description: "Ignored, as `given_name`"}
        }
      }
    },
    responses: [
      ok: {"Signed in", "application/json", Schemas.SessionResponse},
      bad_request: Schemas.error("Missing code, or Apple refused it"),
      forbidden: Schemas.error("Account awaiting activation, or scheduled for deletion"),
      unprocessable_entity: Schemas.error("The account could not be created"),
      service_unavailable: Schemas.error("Apple sign-in not configured")
    ]
  )

  def api_apple_ios_callback(conn, params) do
    case OAuthExchange.apple_ios_params(params["code"]) do
      {:ok, user_params} ->
        sign_in_api(conn, AuthProvider.apple(), user_params)

      {:error, reason} ->
        OAuthExchange.reply_refused(conn, reason)
    end
  end

  operation(:api_providers,
    operation_id: "list_auth_providers",
    summary: "List sign-in providers",
    description: "The OAuth providers a player may currently sign in with.",
    tags: ["Authentication"],
    responses: [
      ok: {"Enabled providers", "application/json", GamendWeb.Schemas.AuthProvidersResponse}
    ]
  )

  def api_providers(conn, _params) do
    reply_data(conn, Enum.map(Providers.enabled(), &Atom.to_string/1))
  end

  operation(:api_session_status,
    operation_id: "oauth_session_status",
    summary: "Poll a provider sign-in",
    description:
      "The state of a sign-in started with `GET /api/v1/auth/{provider}`. " <>
        "`session` carries the tokens once the player finished, and only on the " <>
        "first read after that; every other read has `session: null`.",
    tags: ["Authentication"],
    parameters: [
      session_id: [
        in: :path,
        name: :session_id,
        schema: %OpenApiSpex.Schema{type: :string},
        description: "Session ID from OAuth request",
        required: true
      ]
    ],
    responses: [
      ok: {"Session status", "application/json", Schemas.OAuthSessionStatusResponse},
      not_found: Schemas.error("Session not found")
    ]
  )

  def api_session_status(conn, %{"session_id" => session_id}) do
    case OAuthSessions.get_session(session_id) do
      # A link session is polled by its owner under /api/v1/me.
      %Gamend.OAuthSession{data: %{"link_user_id" => _}} ->
        reply_error(conn, :not_found, "session_not_found", "OAuth session not found")

      %Gamend.OAuthSession{status: status, data: data} ->
        # Hand the tokens over exactly once. Re-served on every read until
        # retention prunes the row a day later, the session id (which travels
        # in a redirect URL, and therefore through browser history, proxies
        # and access logs) would stay a bearer credential for 24 hours after
        # the client had already collected it.
        session = session_of(data)
        if session, do: consume_session_tokens(session_id, data)

        reply_data(conn, %{
          status: status,
          error: Map.get(data, "error", ""),
          message: Map.get(data, "message", ""),
          session: session
        })

      nil ->
        reply_error(conn, :not_found, "session_not_found", "OAuth session not found")
    end
  end

  defp session_of(%{"access_token" => access_token} = data)
       when is_binary(access_token) and access_token != "" do
    %{
      access_token: access_token,
      refresh_token: Map.get(data, "refresh_token", ""),
      expires_in: Map.get(data, "expires_in", Tokens.access_ttl_seconds()),
      user_id: Map.get(data, "user_id", ""),
      username: Map.get(data, "username", ""),
      display_name: Map.get(data, "display_name", "")
    }
  end

  defp session_of(_data), do: nil

  # Blank the token fields on the stored row after they have been served once.
  # Anything else in `data` stays, so the client can still poll for status.
  defp consume_session_tokens(session_id, data) do
    Gamend.OAuthSessions.update_session(
      session_id,
      %{data: Map.drop(data, ~w(access_token refresh_token))}
    )
  end
end
