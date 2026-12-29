defmodule GamendWeb.UserSessionController do
  use GamendWeb, :controller

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias Gamend.OAuth.AuthProvider
  alias GamendWeb.Auth.EmailCode
  alias GamendWeb.LiveHelpers
  alias GamendWeb.Plugs.RateLimiter
  alias GamendWeb.UserAuth

  def create(conn, %{"_action" => "confirmed"} = params) do
    create(conn, params, gettext("Success."))
  end

  def create(conn, params) do
    create(conn, params, gettext("Success."))
  end

  # magic link login
  defp create(conn, %{"user" => %{"token" => token} = user_params}, info) do
    case Accounts.login_user_by_magic_link(token) do
      {:ok, {user, tokens_to_disconnect}} ->
        log_in_by_email(conn, user, tokens_to_disconnect, user_params, info)

      _ ->
        conn
        |> put_flash(:error, gettext("Failed"))
        |> redirect(to: ~p"/users/log_in")
    end
  end

  # The code the log-in page emailed (`UserLive.Login`), typed there.
  defp create(conn, %{"user" => %{"email" => email, "code" => code} = user_params}, info)
       when is_binary(email) and is_binary(code) do
    case Accounts.login_user_by_code(email, code) do
      {:ok, {user, tokens_to_disconnect}} ->
        log_in_by_email(conn, user, tokens_to_disconnect, user_params, info)

      {:error, {:locked, seconds}} ->
        locked(conn, email, seconds)

      {:error, _reason} ->
        conn
        |> put_flash(:error, gettext("Wrong or expired code."))
        |> keep_email(email)
        |> redirect(to: ~p"/users/log_in?step=code")
    end
  end

  # email + password login
  defp create(conn, %{"user" => user_params}, info) do
    %{"email" => email, "password" => password} = user_params

    case Accounts.authenticate_by_password(email, password) do
      # A right password is not a guess: it gives back its per-IP charge.
      {:ok, user} ->
        conn = RateLimiter.refund_login(conn)

        if Accounts.user_activated?(user) do
          conn
          |> put_flash(:info, info)
          |> UserAuth.log_in_user(user, user_params)
        else
          conn
          |> put_flash(:error, gettext("Your account is pending activation."))
          |> redirect(to: ~p"/users/log_in")
        end

      {:error, {:locked, seconds}} ->
        locked(conn, email, seconds)

      # Only after the right password, so it reveals nothing to a guesser.
      {:error, :email_not_confirmed} ->
        conn
        |> RateLimiter.refund_login()
        |> put_flash(
          :error,
          gettext(
            "Confirm your email first with the link we sent you, or log in with an emailed link."
          )
        )
        |> keep_email(email)
        |> redirect(to: ~p"/users/log_in")

      {:error, :invalid_credentials} ->
        # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
        conn
        |> put_flash(:error, gettext("Failed"))
        |> keep_email(email)
        |> redirect(to: ~p"/users/log_in")
    end
  end

  # Signed in by what an email carried, its link or its code: the sessions it
  # ended are cut, and a right one is no guess, so its per-IP charge is back.
  defp log_in_by_email(conn, user, tokens_to_disconnect, user_params, info) do
    conn = RateLimiter.refund_login(conn)

    if Accounts.user_activated?(user) do
      UserAuth.disconnect_sessions(tokens_to_disconnect)

      conn
      |> put_flash(:info, info)
      |> UserAuth.log_in_user(user, user_params)
    else
      conn
      |> put_flash(:error, gettext("Your account is pending activation."))
      |> redirect(to: ~p"/users/log_in")
    end
  end

  # Says as much for an address with no account: the lock counts per address,
  # so it discloses nothing about which ones are registered.
  defp locked(conn, email, seconds) do
    minutes = div(seconds + 59, 60)

    conn
    |> put_flash(
      :error,
      ngettext(
        "Too many failed attempts. Try again in %{count} minute, or sign in with an emailed link.",
        "Too many failed attempts. Try again in %{count} minutes, or sign in with an emailed link.",
        minutes
      )
    )
    |> keep_email(email)
    |> redirect(to: ~p"/users/log_in")
  end

  # The address typed, for the log-in page to show again.
  defp keep_email(conn, email),
    do: put_flash(conn, :email, String.slice(email, 0, Gamend.Limits.get(:max_email)))

  def update_password(conn, %{"user" => user_params} = params) do
    user = Scope.user(conn.assigns.current_scope)

    # The settings page has checked the password already; this holds for a POST
    # that did not come from it. Refused first, so it costs no emailed code.
    with %{valid?: true} <- Accounts.change_user_password(user, user_params, hash_password: false),
         :ok <- Accounts.approve_account_change(user, EmailCode.code(params)),
         {:ok, {user, expired_tokens}} <- Accounts.update_user_password(user, user_params) do
      # disconnect all existing LiveViews with old sessions
      UserAuth.disconnect_sessions(expired_tokens)

      conn
      |> RateLimiter.refund_login()
      |> put_session(:user_return_to, ~p"/users/settings")
      |> put_flash(:info, gettext("Success."))
      # This account, not the posted email: the change ended every session, and
      # a guest has no email to sign in with. A new sign-in, not the old one's.
      |> UserAuth.log_in_user(%{user | authenticated_at: nil}, user_params)
    else
      %Ecto.Changeset{} = changeset ->
        password_refused(conn, changeset)

      {:error, %Ecto.Changeset{} = changeset} ->
        password_refused(conn, changeset)

      {:error, reason} ->
        EmailCode.refuse_change(conn, reason)
    end
  end

  defp password_refused(conn, changeset) do
    conn
    |> put_flash(:error, LiveHelpers.error_message(changeset))
    |> redirect(to: ~p"/users/settings")
  end

  @doc """
  The settings page's Link button: spends the emailed code where linking takes
  one, notes the approval in the session and goes on to the provider, whose
  callback (`GamendWeb.AuthController`) links only what was approved.
  """
  def link_provider(conn, %{"provider" => provider} = params) do
    user = Scope.user(conn.assigns.current_scope)

    with true <- provider in AuthProvider.all(),
         :ok <- Accounts.approve_account_change(user, EmailCode.code(params)) do
      conn
      |> EmailCode.approve_link(user, provider)
      |> redirect(to: "/auth/#{provider}")
    else
      false -> raise GamendWeb.NotFoundError
      {:error, reason} -> EmailCode.refuse_change(conn, reason)
    end
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, gettext("Success."))
    |> UserAuth.log_out_user()
  end

  # The button on the page an emailed confirmation link opens
  # (`UserLive.Confirmation`, `:confirm_email`).
  def confirm(conn, %{"user" => %{"token" => token} = user_params}) when is_binary(token) do
    case Accounts.confirm_user_by_token(token) do
      {:ok, user} ->
        if Accounts.user_activated?(user) do
          # Signed in and sent to settings: an account confirmed by its link
          # has no password yet, and that is where it sets one.
          conn
          |> put_session(:user_return_to, ~p"/users/settings")
          |> put_flash(:info, gettext("Success."))
          |> UserAuth.log_in_user(user, user_params)
        else
          conn
          |> put_flash(:info, gettext("Your account is pending activation."))
          |> redirect(to: ~p"/users/log_in")
        end

      _ ->
        conn
        |> put_flash(:error, gettext("Failed"))
        |> redirect(to: ~p"/users/log_in")
    end
  end

  def confirm(conn, _params) do
    conn
    |> put_flash(:error, gettext("Failed"))
    |> redirect(to: ~p"/users/log_in")
  end
end
