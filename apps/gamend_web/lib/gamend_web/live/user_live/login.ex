defmodule GamendWeb.UserLive.Login do
  use GamendWeb, :live_view

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  require Logger
  require GamendWeb.FormName, as: FormName

  # The step where the emailed code is typed, in the URL.
  @code_step "code"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="mx-auto max-w-narrow space-y-4">
        <div>
          <div data-heading-fit class="flex items-center justify-center gap-3">
            <.page_title
              icon="hero-arrow-right-on-rectangle-solid"
              tone={GamendWeb.HostLayouts.nav_tone("/users/log_in")}
            >
              {if @code_step?, do: gettext("Check your email"), else: gettext("Log in")}
            </.page_title>
          </div>
          <p class="mt-2 text-sm text-muted">
            <%= cond do %>
              <% @code_step? and @sent_to? -> %>
                {gettext("We sent a code to %{email}. Enter it here to log in.", email: @email)}
              <% @code_step? -> %>
              <% @reauth? -> %>
                {gettext("Confirm")}
              <% true -> %>
                <.link
                  navigate={~p"/users/register"}
                  class="text-primary font-semibold hover:underline"
                >
                  {gettext("Register")}
                </.link>
            <% end %>
          </p>
        </div>

        <div :if={local_mail_adapter?()} class="alert alert-info">
          <div>
            <p>You are running the local mail adapter.</p>
            <p>
              To see sent emails, visit <.link href="/dev/mailbox" class="underline">the mailbox page</.link>.
            </p>
          </div>
        </div>

        <.code_step
          :if={@code_step?}
          form={@form}
          email={@email}
          code={@code}
          sent_to?={@sent_to?}
          trigger_submit={@trigger_submit}
        />
        <%= if !@code_step? do %>
          <.log_in_step
            form={@form}
            email={@email}
            email_missing?={@email_missing?}
            reauth?={@reauth?}
            trigger_submit={@trigger_submit}
          />
          <.oauth_buttons action={:login} />
          <.terms_line />
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  attr :form, :any, required: true
  attr :email, :string, required: true
  attr :email_missing?, :boolean, required: true
  attr :reauth?, :boolean, required: true
  attr :trigger_submit, :boolean, required: true

  # One address and one password, then the two ways in beside each other: the
  # password's, or a code emailed to the address typed (`code_form/1`).
  defp log_in_step(assigns) do
    ~H"""
    <div>
      <%!-- `phx-change` on the email input, not the form: a form-level
            change event serializes every field, and the password has no
            business crossing the socket on each keystroke. Only this input
            is sent. The code's form under it carries the form-level binding
            that reconnect recovery needs, with the same `@email`, so an
            address typed here comes back too. --%>
      <.form
        :let={f}
        for={@form}
        id="login_form_password"
        action={~p"/users/log_in"}
        phx-submit="submit_password"
        phx-trigger-action={@trigger_submit}
      >
        <.input
          readonly={@reauth?}
          field={f[:email]}
          value={@email}
          type="email"
          label={gettext("Email")}
          autocomplete="username"
          required
          phx-change="remember_email"
          phx-mounted={JS.focus()}
        />
        <p :if={@email_missing?} id="login_email_missing" class="mb-2 text-sm text-error" role="alert">
          {dgettext("errors", "can't be blank")}
        </p>
        <.input
          field={@form[:password]}
          type="password"
          label={gettext("Password")}
          autocomplete="current-password"
        />
        <%!-- `@form`, not `f`: a `:let` variable re-renders with the slot, and
              a re-render would put the box back to checked under the player. --%>
        <div class="flex items-center justify-between gap-2">
          <.input
            field={@form[:remember_me]}
            type="checkbox"
            label={gettext("Remember me")}
            checked
          />
          <%!-- There is no reset flow: an emailed code logs the player in, and
                the Account page takes a new password without asking for the old one. --%>
          <button
            type="button"
            id="forgot_password_link"
            class="text-primary mb-2 text-sm font-semibold hover:underline"
            phx-click={
              JS.show(to: "#forgot_password_hint")
              |> JS.focus(to: "#login_form_password input[type=email]")
            }
          >
            {gettext("Forgot password?")}
          </button>
        </div>
        <p id="forgot_password_hint" class="mb-2 hidden text-sm text-muted">
          {gettext("Email yourself a login code, then set a new password on your Account page.")}
        </p>
      </.form>
      <div class="grid grid-cols-1 items-end gap-2 sm:grid-cols-2">
        <.button form="login_form_password" class="btn btn-primary w-full">
          <.icon name="hero-arrow-right-on-rectangle-solid" class="size-5 rtl:-scale-x-100" />
          {gettext("Log in")}
        </.button>
        <.code_form form={@form} email={@email}>
          <.button class="btn btn-neutral w-full">
            <.icon name="hero-envelope-solid" class="size-5" />
            {gettext("Email me a login code")}
          </.button>
        </.code_form>
      </div>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :email, :string, required: true
  slot :inner_block, required: true, doc: "its button"

  # Asks for a code to the address typed. The captcha is this form's alone: a
  # returning player with a password never waits for one.
  defp code_form(assigns) do
    ~H"""
    <.form for={@form} id="login_form_code" phx-change="remember_email" phx-submit="send_code">
      <input type="hidden" name={@form[:email].name} value={@email} />
      <.captcha id="login_code_captcha" />
      {render_slot(@inner_block)}
    </.form>
    """
  end

  attr :form, :any, required: true
  attr :email, :string, required: true
  attr :code, :string, required: true
  attr :sent_to?, :boolean, required: true
  attr :trigger_submit, :boolean, required: true

  # The code that was emailed, typed. The step is in the URL, so a phone that
  # comes back from the mail app to a page that reconnects is still here; the
  # address is not, and is asked for again after a reload.
  defp code_step(assigns) do
    ~H"""
    <div class="space-y-2">
      <.form
        for={@form}
        id="login_form_enter_code"
        action={~p"/users/log_in"}
        phx-change="remember_email"
        phx-submit="submit_password"
        phx-trigger-action={@trigger_submit}
      >
        <input :if={@sent_to?} type="hidden" name={@form[:email].name} value={@email} />
        <.input
          :if={!@sent_to?}
          field={@form[:email]}
          value={@email}
          type="email"
          label={gettext("Email")}
          autocomplete="username"
          required
        />
        <.input
          field={@form[:code]}
          value={@code}
          type="text"
          label={gettext("Code")}
          inputmode="numeric"
          autocomplete="one-time-code"
          maxlength="7"
          required
          phx-mounted={JS.focus()}
        />
        <.input field={@form[:remember_me]} type="checkbox" label={gettext("Remember me")} checked />
        <.button class="btn btn-primary w-full">
          <.icon name="hero-check-solid" class="size-5" />
          {gettext("Confirm")}
        </.button>
      </.form>
      <div class="flex flex-wrap items-center justify-center gap-x-4 gap-y-2">
        <.code_form :if={@sent_to?} form={@form} email={@email}>
          <.button class="btn btn-ghost">{gettext("Send the code again")}</.button>
        </.code_form>
        <.link patch={~p"/users/log_in"} class="text-primary text-sm font-semibold hover:underline">
          {gettext("Use another email")}
        </.link>
      </div>
    </div>
    """
  end

  @impl true
  def mount(_params, session, socket) do
    current_user = Scope.user(socket.assigns[:current_scope])

    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        (current_user && current_user.email)

    form = to_form(%{"email" => email}, as: FormName.user())

    client_ip = GamendWeb.LiveHelpers.client_ip(socket, session)

    {:ok,
     assign(socket,
       form: form,
       # The email inputs are bound to this rather than to `form`, so a
       # reconnect's form recovery can put a typed address back without
       # re-rendering (and emptying) the password input beside it.
       email: email,
       # The code typed, for the same reason.
       code: "",
       # A code asked for with no address typed.
       email_missing?: false,
       # The step after the code was sent (`?step=code`), and whether the
       # address it went to is known.
       code_step?: false,
       sent_to?: is_binary(email),
       # Confirming the account already signed in: its address, fixed. Only
       # an account with one: a guest (a device account) or a provider-only
       # one has none to fix, and comes here to log in to another account.
       reauth?: is_binary(current_user && current_user.email),
       trigger_submit: false,
       page_title: gettext("Log in"),
       client_ip: client_ip
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, assign(socket, :code_step?, params["step"] == @code_step)}
  end

  event("remember_email",
    user: {:optional, [email: {:optional, :string}, code: {:optional, :string}]}
  )

  @impl true
  def handle_event("remember_email", %{"user" => %{} = typed}, socket) do
    {:noreply,
     socket
     |> assign(:email, typed["email"] || socket.assigns.email)
     |> assign(:code, typed["code"] || socket.assigns.code)
     |> assign(:email_missing?, false)}
  end

  def handle_event("remember_email", _params, socket), do: {:noreply, socket}

  event("submit_password")

  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  event("send_code", user: [email: {:optional, :string}])

  # The address is the one typed (`remember_email`), which this process has
  # read before this event: the form's own field is a render behind it.
  def handle_event("send_code", params, socket) do
    email = String.trim(socket.assigns.email || get_in(params, ["user", "email"]) || "")

    with false <- email == "",
         :ok <- GamendWeb.LiveHelpers.check_rate_limit(socket.assigns.client_ip, :auth),
         :ok <- GamendWeb.LiveHelpers.check_captcha(socket, params) do
      # Nothing to send, and the page says the same, so only the log can
      # tell. No address in the line: it may be a typo, or anyone's.
      if is_nil(Accounts.get_user_by_email(email)),
        do: Logger.warning("login code not sent: no account with that email")

      :ok =
        Accounts.request_login_code(email, &url(~p"/users/log_in/#{&1}"), notifier(), link: true)

      {:noreply,
       socket
       |> assign(email: email, code: "", sent_to?: true)
       |> push_patch(to: ~p"/users/log_in?#{[step: @code_step]}")}
    else
      true ->
        {:noreply, assign(socket, :email_missing?, true)}

      {:error, %Phoenix.LiveView.Socket{} = socket} ->
        {:noreply, socket}

      {:error, _retry_after} ->
        {:noreply,
         put_flash(socket, :error, gettext("Too many attempts. Please try again later."))}
    end
  end

  # The notifier the sign-up reads, so both send from one place.
  defp notifier,
    do: Application.get_env(:gamend_web, :user_notifier, Gamend.Accounts.UserNotifier)

  # Only show the local-mailbox helper in development builds.
  # In production we may use Swoosh.Local when no SMTP is configured, but we
  # don't want the UI to advertise that to end users.
  defp local_mail_adapter? do
    adapter_is_local? =
      Application.get_env(:gamend_core, Gamend.Mailer)[:adapter] == Swoosh.Adapters.Local

    mailbox_preview_enabled? =
      GamendWeb.Features.enabled?(:mailbox_preview)

    adapter_is_local? and (dev_env?() or mailbox_preview_enabled?)
  end

  defp dev_env? do
    Application.get_env(:gamend_web, :environment, :prod) == :dev
  end
end
