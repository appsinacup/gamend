defmodule GamendWeb.UserLive.Settings.EmailCodeDialog do
  @moduledoc """
  The popup that asks for the emailed code a change to how the account signs
  in takes (`Gamend.Accounts.ChangeApproval`). Save opens it (`approve/2`),
  which emails the code, and the change is made when the right one is entered.
  An account that is not asked for one never sees it: it makes the change at
  once, or goes to sign in again when its sign-in is an old one.
  """

  use GamendWeb, :html
  use GamendWeb.LiveEvents
  import Phoenix.LiveView, only: [put_flash: 3, redirect: 2]
  import GamendWeb.Auth.EmailCode, only: [error_text: 1, sign_in_again_path: 1]

  alias Gamend.Accounts
  alias Gamend.Accounts.ChangeApproval
  alias Gamend.Accounts.EmailCode
  alias GamendWeb.UserLive.Settings.Shared

  @events ~w(email_code_submit email_code_resend email_code_close)
  def events, do: @events

  @typedoc """
  Makes the change with the code entered, nil before one was asked for. It
  checks the code itself, with `Accounts.approve_account_change/2` where it
  writes or `Accounts.check_account_change/2` where a form it posts does, and
  answers why a code was refused.
  """
  @type change ::
          (Phoenix.LiveView.Socket.t(), String.t() | nil ->
             {:ok, Phoenix.LiveView.Socket.t()}
             | {:error, ChangeApproval.refusal()})

  def assign_defaults(socket), do: close(socket)

  def close(socket), do: assign(socket, email_code_change: nil, email_code_error: nil)

  @doc "Makes `change`, first asking for the emailed code when it takes one."
  @spec approve(Phoenix.LiveView.Socket.t(), change()) :: Phoenix.LiveView.Socket.t()
  def approve(socket, change) when is_function(change, 2) do
    case change.(socket, nil) do
      {:ok, socket} -> socket
      {:error, :email_code_required} -> open(socket, change)
      {:error, reason} -> refuse(socket, reason)
    end
  end

  @doc "`approve/2` for a change made here, to `user`: `change` runs once approved."
  @spec approved(socket, Accounts.User.t(), (socket -> socket)) :: socket
        when socket: Phoenix.LiveView.Socket.t()
  def approved(socket, user, change) when is_function(change, 1) do
    approve(socket, fn socket, code ->
      with :ok <- Accounts.approve_account_change(user, code), do: {:ok, change.(socket)}
    end)
  end

  defp refuse(socket, :recent_sign_in_required = reason) do
    tab = socket.assigns.settings_tab

    socket
    |> put_flash(:error, error_text(reason))
    |> redirect(to: sign_in_again_path(~p"/users/settings?tab=#{tab}"))
  end

  defp refuse(socket, reason), do: put_flash(socket, :error, error_text(reason))

  # A code still good is not replaced: a phone that went to its mail app comes
  # back to a page reloaded without the popup, and Save must not make the code
  # just read there worthless.
  defp open(socket, change) do
    user = Shared.current_user(socket)
    sent = if EmailCode.pending?(user), do: :ok, else: send_code(user)

    case sent do
      :ok -> assign(socket, email_code_change: change, email_code_error: nil)
      {:error, reason} -> put_flash(socket, :error, error_text(reason))
    end
  end

  attr :open, :boolean, required: true
  attr :email, :string, default: nil
  attr :error, :string, default: nil

  def email_code_dialog(assigns) do
    ~H"""
    <div
      :if={@open}
      id="email-code-dialog"
      class="modal modal-open"
      role="dialog"
      aria-modal="true"
      aria-labelledby="email-code-title"
      phx-window-keydown="email_code_close"
      phx-key="Escape"
    >
      <.focus_wrap id="email-code-focus" class="modal-box">
        <.pop_head
          title={gettext("Confirm")}
          title_id="email-code-title"
          phx-click="email_code_close"
        />
        <p class="mt-2 text-sm text-muted">
          {gettext("We emailed a code to %{email}. Enter it to make this change.", email: @email)}
        </p>
        <form id="email-code-form" phx-submit="email_code_submit" class="mt-4 space-y-3">
          <.input
            id="email-code"
            name="email_code"
            value=""
            type="text"
            label={gettext("Code")}
            inputmode="numeric"
            autocomplete="one-time-code"
            phx-mounted={JS.focus()}
            required
          />
          <p :if={@error} id="email-code-error" role="alert" class="text-sm text-error">{@error}</p>
          <button
            id="email-code-resend"
            type="button"
            phx-click="email_code_resend"
            class="btn btn-ghost btn-sm"
            data-btn-keep
          >
            <.icon name="hero-envelope-solid" class="size-4" />
            {gettext("Send a new code")}
          </button>
          <div class="modal-action" data-btn-keep>
            <button type="button" phx-click="email_code_close" class="btn btn-ghost btn-sm">
              <.icon name="hero-x-mark-solid" class="size-4" />
              {gettext("Cancel")}
            </button>
            <button id="email-code-confirm" type="submit" class="btn btn-primary btn-sm">
              <.icon name="hero-check-solid" class="size-4" />
              {gettext("Confirm")}
            </button>
          </div>
        </form>
      </.focus_wrap>
      <div class="modal-backdrop" phx-click="email_code_close"></div>
    </div>
    """
  end

  event("email_code_submit", email_code: :string)

  def handle_event("email_code_submit", params, %{assigns: %{email_code_change: change}} = socket)
      when is_function(change, 2) do
    case change.(socket, params["email_code"] || "") do
      {:ok, socket} -> {:noreply, close(socket)}
      # No code is asked for any more (the setting was turned off meanwhile).
      {:error, :recent_sign_in_required = reason} -> {:noreply, refuse(socket, reason)}
      {:error, reason} -> {:noreply, assign(socket, :email_code_error, error_text(reason))}
    end
  end

  # Closed since, as by a second press of Confirm.
  def handle_event("email_code_submit", _params, socket), do: {:noreply, socket}

  event("email_code_resend")

  def handle_event("email_code_resend", _params, socket) do
    case send_code(Shared.current_user(socket)) do
      :ok ->
        {:noreply,
         socket
         |> assign(:email_code_error, nil)
         |> put_flash(:info, gettext("Check your email for the code."))}

      {:error, reason} ->
        {:noreply, assign(socket, :email_code_error, error_text(reason))}
    end
  end

  event("email_code_close")
  def handle_event("email_code_close", _params, socket), do: {:noreply, close(socket)}

  defp send_code(user), do: Accounts.request_email_code(user, notifier())

  defp notifier,
    do: Application.get_env(:gamend_web, :user_notifier, Gamend.Accounts.UserNotifier)
end
