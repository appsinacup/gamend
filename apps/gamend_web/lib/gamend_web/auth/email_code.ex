defmodule GamendWeb.Auth.EmailCode do
  @moduledoc """
  `Gamend.Accounts.EmailCode` on the web side: the check every API change to
  how an account signs in runs behind, and a browser's approval to link a
  provider, which has to survive the trip to the provider's page.
  """

  use GamendWeb, :verified_routes
  use Gettext, backend: GamendWeb.Gettext

  import GamendWeb.Reply
  import Phoenix.Controller, only: [put_flash: 3, redirect: 2]
  import Plug.Conn

  alias Gamend.Accounts
  alias Gamend.Accounts.ChangeApproval
  alias Gamend.Accounts.User
  alias GamendWeb.Schemas
  alias OpenApiSpex.Schema

  @param "email_code"

  @link_approval :provider_link_approval
  # As long as it takes to press the button and land on `/auth/<provider>`
  # (and, for Steam, which has no state row, to come back from it).
  @link_approval_seconds 600

  @doc "The `email_code` field of a request body."
  @spec schema() :: Schema.t()
  def schema do
    %Schema{
      type: :string,
      description:
        "The six digits `request_current_user_email_code` emailed. Only read when the " <>
          "server requires email verification (`403 email_code_required` without it)."
    }
  end

  def required_response,
    do:
      Schemas.error(
        "The change takes an emailed code (email_code_required), or the account's own " <>
          "address is not confirmed (email_not_confirmed)"
      )

  def locked_response,
    do: Schemas.error("Too many wrong codes for this address (account_locked)")

  @doc """
  Runs `fun`, which answers the request, once `params` carry the code the
  change takes, if it takes one; else answers why not.
  """
  @spec gate(Plug.Conn.t(), User.t(), map(), (-> Plug.Conn.t())) :: Plug.Conn.t()
  def gate(conn, %User{} = user, params, fun) when is_function(fun, 0) do
    case Accounts.verify_email_code(user, code(params)) do
      :ok -> fun.()
      {:error, reason} -> reply_refused(conn, reason)
    end
  end

  @doc "The code a request or a form carries, or nil."
  @spec code(map()) :: String.t() | nil
  def code(%{@param => code}) when is_binary(code), do: code
  def code(_params), do: nil

  @spec reply_refused(Plug.Conn.t(), atom() | {:locked, pos_integer()}) :: Plug.Conn.t()
  def reply_refused(conn, {:locked, seconds}) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> reply_error(
      :too_many_requests,
      "account_locked",
      "Too many wrong attempts. Ask for a new code later."
    )
  end

  def reply_refused(conn, reason), do: reply_reason(conn, reason)

  @doc """
  Sends a browser back to its settings with why the account change was refused,
  or to sign in again when that is what it takes.
  """
  @spec refuse_change(Plug.Conn.t(), ChangeApproval.refusal() | :email_not_confirmed) ::
          Plug.Conn.t()
  def refuse_change(conn, reason) do
    to =
      if reason == :recent_sign_in_required,
        do: sign_in_again_path(~p"/users/settings"),
        else: ~p"/users/settings"

    conn
    |> put_flash(:error, error_text(reason))
    |> redirect(to: to)
  end

  @doc "The sign-in page, which comes back to `path`."
  @spec sign_in_again_path(String.t()) :: String.t()
  def sign_in_again_path(path), do: ~p"/users/log_in?#{[return_to: path]}"

  @doc "What a refused code says on a page."
  @spec error_text(atom() | {:locked, pos_integer()}) :: String.t()
  def error_text({:locked, _seconds}), do: gettext("Too many attempts. Please try again later.")

  def error_text(:email_not_confirmed) do
    gettext("Confirm your email first with the link we sent you, or log in with an emailed link.")
  end

  def error_text(:recent_sign_in_required), do: gettext("Log in again to make this change.")
  def error_text(:email_code_required), do: gettext("Enter the code we email you first.")
  def error_text(:wrong_code), do: gettext("That code is not valid.")

  @doc "Notes in the browser's session that `user` approved linking `provider`."
  @spec approve_link(Plug.Conn.t(), User.t(), String.t()) :: Plug.Conn.t()
  def approve_link(conn, %User{id: id}, provider) do
    put_session(conn, @link_approval, %{
      "user_id" => id,
      "provider" => provider,
      "at" => System.system_time(:second)
    })
  end

  @doc """
  Takes the session's approval: `{conn, user_id}` of the account it was given
  for when it is for `provider` and recent, else `{conn, nil}`. Once only.
  """
  @spec pop_link_approval(Plug.Conn.t(), String.t()) :: {Plug.Conn.t(), String.t() | nil}
  def pop_link_approval(conn, provider) do
    case get_session(conn, @link_approval) do
      %{"user_id" => id, "provider" => ^provider, "at" => at} ->
        fresh? = System.system_time(:second) - at <= @link_approval_seconds
        {delete_session(conn, @link_approval), if(fresh?, do: id)}

      _other ->
        {conn, nil}
    end
  end
end
