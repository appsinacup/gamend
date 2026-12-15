defmodule GamendWeb.UserSessionController do
  use GamendWeb, :controller

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias GamendWeb.CoreComponents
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

      _ ->
        conn
        |> put_flash(:error, gettext("Failed"))
        |> redirect(to: ~p"/users/log_in")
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

      # Says as much for an address with no account: the lock counts per
      # address, so it discloses nothing about which ones are registered.
      {:error, {:locked, seconds}} ->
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
        |> put_flash(:email, String.slice(email, 0, Gamend.Limits.get(:max_email)))
        |> redirect(to: ~p"/users/log_in")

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
        |> put_flash(:email, String.slice(email, 0, Gamend.Limits.get(:max_email)))
        |> redirect(to: ~p"/users/log_in")

      {:error, :invalid_credentials} ->
        # In order to prevent user enumeration attacks, don't disclose whether the email is registered.
        conn
        |> put_flash(:error, gettext("Failed"))
        |> put_flash(:email, String.slice(email, 0, Gamend.Limits.get(:max_email)))
        |> redirect(to: ~p"/users/log_in")
    end
  end

  def update_password(conn, %{"user" => user_params} = params) do
    user = Scope.user(conn.assigns.current_scope)

    # The settings page has checked the password already; this holds for a POST
    # that did not come from it.
    with {:recent, true} <- {:recent, Accounts.sudo_mode?(user)},
         {:ok, {_user, expired_tokens}} <- Accounts.update_user_password(user, user_params) do
      # disconnect all existing LiveViews with old sessions
      UserAuth.disconnect_sessions(expired_tokens)

      conn
      |> put_session(:user_return_to, ~p"/users/settings")
      |> create(params, gettext("Success."))
    else
      {:recent, false} ->
        conn
        |> put_flash(:error, gettext("Failed"))
        |> redirect(to: ~p"/users/log_in")

      {:error, %Ecto.Changeset{errors: [{_field, error} | _]}} ->
        conn
        |> put_flash(:error, CoreComponents.translate_error(error))
        |> redirect(to: ~p"/users/settings")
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
