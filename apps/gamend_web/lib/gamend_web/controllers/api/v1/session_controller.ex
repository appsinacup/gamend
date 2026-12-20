defmodule GamendWeb.Api.V1.SessionController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Gamend.Accounts
  alias Gamend.Accounts.Username
  alias Gamend.Accounts.UsernameGenerator
  alias Gamend.Captcha
  alias GamendWeb.Auth.Guardian
  alias GamendWeb.Auth.Tokens
  alias GamendWeb.Plugs.RateLimiter
  alias GamendWeb.Schemas
  alias GamendWeb.Schemas.{OkResponse, RegistrationResponse, SessionResponse}
  alias GamendWeb.UserAuth
  alias OpenApiSpex.Schema

  require GamendWeb.Auth.TokenType, as: TokenType

  tags(["Authentication"])

  operation(:create,
    operation_id: "login",
    summary: "Login",
    description:
      "Authenticate user with email and password. Sent with a guest's access token " <>
        "(`Authorization: Bearer`), what the guest did is merged into the account and the " <>
        "guest deleted, as the website's sign-in does; any other token is ignored here.",
    request_body: {
      "Login credentials",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "User email"},
          password: %Schema{type: :string, format: :password, description: "User password"}
        },
        required: [:email, :password],
        example: %{
          email: "user@example.com",
          password: "securepassword123"
        }
      }
    },
    responses: [
      ok: {"Login successful", "application/json", SessionResponse},
      unauthorized: Schemas.error("Invalid credentials"),
      forbidden:
        Schemas.error(
          "The email is not confirmed yet (`email_not_confirmed`), the account awaits " <>
            "activation, or it is scheduled for deletion"
        ),
      too_many_requests:
        Schemas.error(
          "Too many failed passwords for this email: password sign-in is locked for the " <>
            "number of seconds in Retry-After (`account_locked`)"
        )
    ]
  )

  def create(conn, %{"email" => email, "password" => password}) do
    case Accounts.authenticate_by_password(email, password) do
      # A right password is not a guess: it gives back its per-IP charge.
      {:ok, user} ->
        conn = RateLimiter.refund_login(conn)

        case Tokens.refusal(user) do
          nil ->
            maybe_attach_device(conn, user)
            UserAuth.merge_guest(conn.assigns[:guest], user)
            issue_tokens(conn, user)

          {status, code, message} ->
            reply_error(conn, status, code, message)
        end

      {:error, {:locked, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> reply_error(
          :too_many_requests,
          "account_locked",
          "Too many failed sign-in attempts. Try again later, or sign in with an emailed link."
        )

      {:error, :email_not_confirmed} ->
        reply_error(
          RateLimiter.refund_login(conn),
          :forbidden,
          "email_not_confirmed",
          "Confirm your email address with the link we sent to it, then log in again. " <>
            "If the link has expired, sign in on the website with an emailed login link, " <>
            "then set a new password in your account settings."
        )

      {:error, :invalid_credentials} ->
        reply_error(conn, :unauthorized, "invalid_credentials", "Invalid email or password")
    end
  end

  operation(:register,
    operation_id: "register",
    summary: "Register",
    description:
      "Create an account with an email and queue its confirmation email, as browser " <>
        "sign-up does. The email carries a link and a six-digit code. Registering is not " <>
        "a sign-in: it answers the new account, never tokens. The password is chosen " <>
        "once the inbox is proved, with the code (`confirm_registration`, which also " <>
        "signs in), or in the settings the link opens. The response does not wait for " <>
        "the email, which is sent and " <>
        "retried in the background (`resend_confirmation` sends it again). The server's " <>
        "first account becomes the admin, and confirms with its email like any other. " <>
        "Account activation (`GAMEND_AUTH_REQUIRE_ACTIVATION`) applies at sign-in, as for " <>
        "every sign-up. When the server requires it (`GAMEND_CAPTCHA_API_REGISTER`), a " <>
        "Cloudflare Turnstile token goes in `captcha_token`.",
    request_body: {
      "Registration",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "User email"},
          username: %Schema{
            type: :string,
            description: "Optional; one is generated when it is left out"
          },
          captcha_token: %Schema{
            type: :string,
            description: "Turnstile token, when the server requires a captcha"
          }
        },
        required: [:email],
        example: %{email: "user@example.com"}
      }
    },
    responses: [
      created: {"Account created; not signed in", "application/json", RegistrationResponse},
      bad_request: Schemas.error("Email missing (missing_param)"),
      forbidden:
        Schemas.error(
          "The captcha failed, or a plugin refused the sign-up (registration_refused)"
        ),
      conflict: Schemas.error("Username already taken"),
      unprocessable_entity: Schemas.error("Invalid email or username"),
      service_unavailable: Schemas.error("The captcha check could not be completed")
    ]
  )

  def register(conn, %{"email" => email} = params) when is_binary(email) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    case Captcha.verify_api_register(params["captcha_token"], ip) do
      :ok ->
        params
        |> Map.take(["email", "username"])
        |> Accounts.register_unconfirmed_user_and_deliver(&confirm_url/1, notifier())
        |> registered(conn, params)

      {:error, :unavailable} ->
        reply_error(
          conn,
          :service_unavailable,
          "captcha_unavailable",
          "The captcha could not be verified, try again"
        )

      {:error, :missing} ->
        reply_error(conn, :forbidden, "captcha_required", "A captcha_token is required")

      {:error, :invalid} ->
        reply_error(conn, :forbidden, "captcha_invalid", "Captcha verification failed")
    end
  end

  def register(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email is required")
  end

  operation(:confirm_registration,
    operation_id: "confirm_registration",
    summary: "Confirm a registration with its code",
    description:
      "Confirm the account `register` made with the six-digit code from its email, " <>
        "choose its password, and sign in: answers a session, as `login` does. The code " <>
        "proves the inbox, so this is where the password is set. Spaces and a dash in the " <>
        "code are ignored. A wrong, spent or expired code and an address with no account " <>
        "waiting both answer `401 invalid_code`. The code still works after the email's " <>
        "link was opened, on a computer say, and sets the password then; once the account " <>
        "has one, the right code answers `409 already_confirmed`: log in instead. Wrong codes " <>
        "count toward the address's sign-in lockout, shared with passwords: the one that " <>
        "locks it answers `429 account_locked` and voids the code, so `resend_confirmation` " <>
        "sends a new one once the lock lifts; the link in the email keeps working. The " <>
        "password is checked before the code, so a refused one (`422`) costs no attempt. " <>
        "Signing in revokes every earlier token of the account. Sent with a guest's access " <>
        "token, the guest's progress becomes the new account's, as `login` merges it.",
    request_body: {
      "Registration code",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The address registered"},
          code: %Schema{type: :string, description: "The six digits from the email"},
          password: %Schema{
            type: :string,
            format: :password,
            description: "The account's password from now on"
          }
        },
        required: [:email, :code, :password],
        example: %{email: "user@example.com", code: "042137", password: "securepassword123"}
      }
    },
    responses: [
      ok: {"Confirmed and signed in", "application/json", SessionResponse},
      bad_request: Schemas.error("Email, code or password missing (missing_param)"),
      unauthorized: Schemas.error("Wrong, spent or expired code (invalid_code)"),
      conflict:
        Schemas.error(
          "The right code, but the account has a password already: log in (already_confirmed)"
        ),
      forbidden:
        Schemas.error("Confirmed, but the account awaits activation or is scheduled for deletion"),
      unprocessable_entity: Schemas.error("The password is refused"),
      too_many_requests:
        Schemas.error("Too many wrong codes or passwords for this address (account_locked)")
    ]
  )

  def confirm_registration(conn, %{"email" => email, "code" => code, "password" => password})
      when is_binary(email) and is_binary(code) and is_binary(password) do
    case Accounts.confirm_user_by_code(email, code, password) do
      {:ok, {user, expired_tokens}} ->
        GamendWeb.UserAuth.disconnect_sessions(expired_tokens)

        case Tokens.refusal(user) do
          nil ->
            UserAuth.merge_guest(conn.assigns[:guest], user)
            issue_tokens(conn, user)

          {status, error_code, message} ->
            reply_error(conn, status, error_code, message)
        end

      {:error, %Ecto.Changeset{} = changeset} ->
        unprocessable(conn, changeset)

      {:error, {:locked, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> reply_error(
          :too_many_requests,
          "account_locked",
          "Too many wrong attempts. Try again later, or confirm with the link in the email."
        )

      {:error, :invalid_code} ->
        reply_error(conn, :unauthorized, "invalid_code", "Wrong or expired code")

      {:error, :already_confirmed} ->
        reply_error(
          conn,
          :conflict,
          "already_confirmed",
          "This email is confirmed and has a password: log in with it"
        )
    end
  end

  def confirm_registration(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email, code and password are required")
  end

  operation(:resend_confirmation,
    operation_id: "resend_confirmation",
    summary: "Send the confirmation email again",
    description:
      "Queue a new confirmation email, with a new code, for the account `register` made " <>
        "and nobody has confirmed. Only the newest code works. Always answers " <>
        "`{\"ok\": true}`, whether or not the address has such an account, so it tells " <>
        "no one which addresses are registered; at most one email per account per minute " <>
        "goes out.",
    request_body: {
      "Address",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The address registered"}
        },
        required: [:email],
        example: %{email: "user@example.com"}
      }
    },
    responses: [
      ok: {"Queued, if there was anything to send", "application/json", OkResponse},
      bad_request: Schemas.error("Email missing (missing_param)")
    ]
  )

  def resend_confirmation(conn, %{"email" => email}) when is_binary(email) do
    :ok = Accounts.resend_confirmation(email, &confirm_url/1, notifier())
    reply_ok(conn)
  end

  def resend_confirmation(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email is required")
  end

  operation(:request_password_reset,
    operation_id: "request_password_reset",
    summary: "Email a code to set a new password",
    description:
      "A password forgotten, in a game: queue an email with six digits that " <>
        "`reset_password` takes with the new password. Only the newest code works. Always " <>
        "answers `{\"ok\": true}`, whether or not the address has an account, so it tells " <>
        "no one which addresses are registered; at most one email per account per minute " <>
        "goes out.",
    request_body: {
      "Address",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The account's address"}
        },
        required: [:email],
        example: %{email: "user@example.com"}
      }
    },
    responses: [
      ok: {"Queued, if there was anything to send", "application/json", OkResponse},
      bad_request: Schemas.error("Email missing (missing_param)")
    ]
  )

  def request_password_reset(conn, %{"email" => email}) when is_binary(email) do
    :ok = Accounts.request_password_reset(email, &confirm_url/1, notifier())
    reply_ok(conn)
  end

  def request_password_reset(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email is required")
  end

  operation(:reset_password,
    operation_id: "reset_password",
    summary: "Set a new password with the emailed code",
    description:
      "The six digits `request_password_reset` emailed and the account's new password: " <>
        "set, and signed in, answering a session as `login` does. An account not yet " <>
        "confirmed is confirmed by it, since the code proves the inbox. Spaces and a dash " <>
        "in the code are ignored. A wrong, spent or expired code and an address with no " <>
        "account both answer `401 invalid_code`; wrong codes count toward the address's " <>
        "sign-in lockout, shared with passwords, and the one that locks it answers " <>
        "`429 account_locked` and voids the code. The password is checked before the code, " <>
        "so a refused one (`422`) costs no attempt. Every earlier token of the account is " <>
        "revoked. Sent with a guest's access token, the guest's progress is merged into " <>
        "the account, as `login` merges it.",
    request_body: {
      "Reset code",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The account's address"},
          code: %Schema{type: :string, description: "The six digits from the email"},
          password: %Schema{
            type: :string,
            format: :password,
            description: "The account's password from now on"
          }
        },
        required: [:email, :code, :password],
        example: %{email: "user@example.com", code: "042137", password: "securepassword123"}
      }
    },
    responses: [
      ok: {"Password set and signed in", "application/json", SessionResponse},
      bad_request: Schemas.error("Email, code or password missing (missing_param)"),
      unauthorized: Schemas.error("Wrong, spent or expired code (invalid_code)"),
      forbidden: Schemas.error("The account awaits activation or is scheduled for deletion"),
      unprocessable_entity: Schemas.error("The password is refused"),
      too_many_requests:
        Schemas.error("Too many wrong codes or passwords for this address (account_locked)")
    ]
  )

  def reset_password(conn, %{"email" => email, "code" => code, "password" => password})
      when is_binary(email) and is_binary(code) and is_binary(password) do
    email |> Accounts.reset_password_by_code(code, password) |> code_signed_in(conn)
  end

  def reset_password(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email, code and password are required")
  end

  operation(:request_login_code,
    operation_id: "request_login_code",
    summary: "Email a code to log in",
    description:
      "The magic link of a game, which has no page to open a link in: queue an email " <>
        "with six digits that `login_with_code` signs in with. Only the newest code works. " <>
        "Always answers `{\"ok\": true}`, whether or not the address has an account, so it " <>
        "tells no one which addresses are registered; at most one email per account per " <>
        "minute goes out.",
    request_body: {
      "Address",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The account's address"}
        },
        required: [:email],
        example: %{email: "user@example.com"}
      }
    },
    responses: [
      ok: {"Queued, if there was anything to send", "application/json", OkResponse},
      bad_request: Schemas.error("Email missing (missing_param)")
    ]
  )

  def request_login_code(conn, %{"email" => email}) when is_binary(email) do
    :ok = Accounts.request_login_code(email, &confirm_url/1, notifier())
    reply_ok(conn)
  end

  def request_login_code(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email is required")
  end

  operation(:login_with_code,
    operation_id: "login_with_code",
    summary: "Log in with the emailed code",
    description:
      "The six digits `request_login_code` emailed: signed in, answering a session as " <>
        "`login` does, as the magic link signs in on the site. A confirmed account keeps " <>
        "its password and sessions; one not yet confirmed is confirmed, its password " <>
        "dropped and every earlier token revoked. Any code the server emailed the address " <>
        "signs in. Spaces and a dash in the code are ignored. A wrong, spent or expired " <>
        "code and an address with no account both answer `401 invalid_code`; wrong codes " <>
        "count toward the address's sign-in lockout, shared with passwords, and the one " <>
        "that locks it answers `429 account_locked` and voids the code. Sent with a " <>
        "guest's access token, the guest's progress is merged into the account, as " <>
        "`login` merges it.",
    request_body: {
      "Login code",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The account's address"},
          code: %Schema{type: :string, description: "The six digits from the email"}
        },
        required: [:email, :code],
        example: %{email: "user@example.com", code: "042137"}
      }
    },
    responses: [
      ok: {"Signed in", "application/json", SessionResponse},
      bad_request: Schemas.error("Email or code missing (missing_param)"),
      unauthorized: Schemas.error("Wrong, spent or expired code (invalid_code)"),
      forbidden: Schemas.error("The account awaits activation or is scheduled for deletion"),
      too_many_requests:
        Schemas.error("Too many wrong codes or passwords for this address (account_locked)")
    ]
  )

  def login_with_code(conn, %{"email" => email, "code" => code})
      when is_binary(email) and is_binary(code) do
    email |> Accounts.login_user_by_code(code) |> code_signed_in(conn)
  end

  def login_with_code(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "email and code are required")
  end

  # An emailed code redeemed: the session, or why not.
  defp code_signed_in(result, conn) do
    case result do
      {:ok, {user, expired_tokens}} ->
        GamendWeb.UserAuth.disconnect_sessions(expired_tokens)

        case Tokens.refusal(user) do
          nil ->
            # A sign-in like any other: a guest's client brings its progress.
            UserAuth.merge_guest(conn.assigns[:guest], user)
            issue_tokens(conn, user)

          {status, error_code, message} ->
            reply_error(conn, status, error_code, message)
        end

      {:error, %Ecto.Changeset{} = changeset} ->
        unprocessable(conn, changeset)

      {:error, {:locked, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> reply_error(
          :too_many_requests,
          "account_locked",
          "Too many wrong attempts. Try again later with a new code."
        )

      {:error, :invalid_code} ->
        reply_error(conn, :unauthorized, "invalid_code", "Wrong or expired code")
    end
  end

  defp confirm_url(token), do: url(~p"/users/confirm/#{token}")

  # The notifier the browser sign-up reads, so both paths send one email.
  defp notifier,
    do: Application.get_env(:gamend_web, :user_notifier, Gamend.Accounts.UserNotifier)

  # Not a sign-in, unlike device login, which creates an account and signs it
  # in at once: registering proves nothing about the inbox, and a token here
  # would let anyone play as any address. The emailed code signs in, through
  # `confirm_registration/2`.
  defp registered({:ok, user}, conn, _params) do
    reply_data(conn, :created, %{
      user_id: user.id,
      username: user.username || "",
      display_name: user.display_name || "",
      email_confirmed: not is_nil(user.confirmed_at)
    })
  end

  # An email someone already has answers as a free one does, and its owner gets
  # an email: a 409 told anyone who asked which addresses have accounts.
  defp registered({:error, %Ecto.Changeset{} = changeset}, conn, params) do
    others = Accounts.drop_email_taken(changeset)

    if Accounts.email_taken?(changeset) and others.valid? do
      Accounts.notify_existing_account(
        params["email"],
        &confirm_url/1,
        &url(~p"/users/log_in/#{&1}"),
        notifier()
      )

      reply_data(conn, :created, %{
        user_id: Gamend.UUIDv7.generate(),
        username: unclaimed_username(params),
        display_name: "",
        email_confirmed: false
      })
    else
      unprocessable_or_conflict(conn, others)
    end
  end

  # A `before_user_register` plugin refused the sign-up. The email is queued,
  # never sent here, so it cannot fail this request.
  defp registered({:error, reason}, conn, _params) do
    message = if is_binary(reason), do: reason, else: "The registration was refused"
    reply_error(conn, :forbidden, "registration_refused", message)
  end

  defp unclaimed_username(%{"username" => username}) when is_binary(username) and username != "",
    do: Username.normalize(username)

  defp unclaimed_username(_params), do: UsernameGenerator.generate()

  operation(:create_device,
    operation_id: "device_login",
    summary: "Device login",
    description: "Authenticate or create a device-backed user using a device_id (no password).",
    request_body: {
      "Device login",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          device_id: %Schema{type: :string, description: "Device identifier string"}
        },
        required: [:device_id],
        example: %{device_id: "device:uuid-or-some-string"}
      }
    },
    responses: [
      ok: {"Login successful", "application/json", SessionResponse},
      bad_request: Schemas.error("Unable to create device user"),
      forbidden:
        Schemas.error(
          "Device auth disabled, or account awaiting activation or scheduled for deletion"
        )
    ]
  )

  # Device-based login: create or find a user for a given device_id and
  # return JWTs. This enables SDKs to authenticate with a simple device_id.
  # Device-specific login endpoint. This route accepts only a device_id
  # and returns JWT tokens for the device's user.
  def create_device(conn, %{"device_id" => device_id}) when is_binary(device_id) do
    if Accounts.device_auth_enabled?() do
      case Accounts.find_or_create_from_device(device_id) do
        {:ok, user} ->
          case Tokens.refusal(user) do
            nil -> issue_tokens(conn, user)
            {status, code, message} -> reply_error(conn, status, code, message)
          end

        {:error, changeset} ->
          unprocessable(conn, changeset)
      end
    else
      reply_error(conn, :forbidden, "device_auth_disabled", "Device login is disabled")
    end
  end

  operation(:delete,
    operation_id: "logout",
    summary: "Logout",
    description:
      "Revoke the caller's tokens. Send the access or refresh token in the " <>
        "Authorization header. This signs the account out on every device, because " <>
        "revocation works by bumping the account's token version. Always returns 200, " <>
        "so a client with an already-expired token can still complete sign-out.",
    parameters: [],
    responses: [
      ok: {"Logout successful", "application/json", OkResponse}
    ]
  )

  # Sign-out revokes: a client that has "logged out" must not keep a working
  # access token, or a refresh token it could renew for good.
  #
  # There is no per-token denylist to revoke against, so revocation is
  # `token_version`, which is account-wide. Callers are told that plainly above.
  # The route is unauthenticated, so the token is read here rather than by a
  # pipeline: sign-out must not fail merely because the token already expired.
  def delete(conn, _params) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, claims} <- Guardian.decode_and_verify(token),
         {:ok, user} <- Guardian.resource_from_claims(claims) do
      _ = Accounts.revoke_all_tokens(user)
    end

    reply_ok(conn)
  end

  operation(:refresh,
    operation_id: "refresh_token",
    summary: "Refresh access token",
    security: [],
    description:
      "Exchange a valid refresh token for a new access token and a new refresh token, " <>
        "whose lifetime starts again: a client that keeps renewing stays signed in, and " <>
        "one unused for the refresh token's lifetime signs in again. Keep the refresh " <>
        "token the answer brings.",
    request_body: {
      "Refresh token",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          refresh_token: %Schema{type: :string, description: "Valid refresh token"}
        },
        required: [:refresh_token],
        example: %{
          refresh_token: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9..."
        }
      }
    },
    responses: [
      ok: {"Token refreshed successfully", "application/json", SessionResponse},
      unauthorized: Schemas.error("Invalid or expired refresh token"),
      bad_request: Schemas.error("Bad request")
    ]
  )

  def refresh(conn, %{"refresh_token" => refresh_token}) do
    case refresh_user(refresh_token) do
      {:ok, user, claims} ->
        reply_data(conn, Tokens.renew(user, claims))

      {:error, :invalid_refresh_token} ->
        reply_error(
          conn,
          :unauthorized,
          "invalid_refresh_token",
          "Invalid or expired refresh token"
        )
    end
  end

  def refresh(conn, _params) do
    reply_error(conn, :bad_request, "missing_param", "refresh_token is required")
  end

  # The user a refresh token is good for. Whatever is wrong with it means the
  # same thing to the client, which has to sign in again: a JWT that does not
  # verify or has expired, an access token sent as a refresh token (the
  # `typ` claim), and the reasons `Guardian.resource_from_claims/1` gives
  # (`token_revoked`, `account_deactivated`, `signed_out`, `user_not_found`,
  # `invalid_id`, `no_subject`). Which one is not the client's to know.
  defp refresh_user(refresh_token) do
    with {:ok, claims} <-
           Guardian.decode_and_verify(refresh_token, %{"typ" => TokenType.refresh()}),
         {:ok, user} <- Guardian.resource_from_claims(claims) do
      {:ok, user, claims}
    else
      {:error, _not_a_session} -> {:error, :invalid_refresh_token}
    end
  end

  # Best-effort device attachment when device_id is provided during email login
  defp maybe_attach_device(conn, user) do
    with %{"device_id" => device_id} when is_binary(device_id) <- conn.body_params,
         true <- is_nil(user.device_id),
         true <- Accounts.device_auth_enabled?() do
      _ = Accounts.attach_device_to_user(user, device_id)
    end

    :ok
  end

  # Only real logins reach here (password, device and a registration's code;
  # registering is not one);
  # `refresh/2` renews without the login side effects. Provider sign-ins go through the same
  # `Tokens.sign_in/1`.
  defp issue_tokens(conn, user), do: reply_data(conn, Tokens.sign_in(user))
end
