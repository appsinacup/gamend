defmodule GamendWeb.UserLive.Registration do
  use GamendWeb, :live_view

  alias Gamend.Accounts
  alias Gamend.Accounts.{Scope, User, UserToken}
  alias Gamend.Repo

  require Gamend.Accounts.TokenContext, as: TokenContext
  require GamendWeb.FormName, as: FormName

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="mx-auto max-w-narrow space-y-4">
        <div>
          <div data-heading-fit class="flex items-center justify-center gap-3">
            <.page_title
              icon="hero-user-plus-solid"
              tone={GamendWeb.HostLayouts.nav_tone("/users/register")}
            >
              {gettext("Register")}
            </.page_title>
          </div>
          <p class="text-sm text-muted mt-2">
            <.link navigate={~p"/users/log_in"} class="text-primary font-semibold hover:underline">
              {gettext("Log in")}
            </.link>
          </p>
        </div>

        <.form for={@form} id="registration_form" phx-submit="save" phx-change="validate">
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            required
            phx-mounted={JS.focus()}
          />

          <.captcha id="registration_captcha" />

          <.button
            phx-disable-with={gettext("Loading...")}
            class="btn btn-primary w-full"
          >
            <.icon name="hero-user-plus-solid" class="size-5" />
            {gettext("Register")}
          </.button>
        </.form>

        <.oauth_buttons action={:register} />
        <.terms_line />
      </div>
    </Layouts.app>
    """
  end

  @impl true
  # A guest (an anonymous account, `Scope.anonymous?/1`) registers like anyone
  # else; the email then goes on the account they are already using, so it
  # keeps everything (`Accounts.upgrade_anonymous_user_and_deliver/4`).
  def mount(params, session, %{assigns: %{current_scope: %{user_id: user_id} = scope}} = socket)
      when is_binary(user_id) do
    if Scope.anonymous?(scope) do
      mount_form(params, session, socket)
    else
      require Logger
      Logger.info("[Registration] User already logged in, redirecting to signed_in_path")
      {:ok, Phoenix.LiveView.redirect(socket, external: ~p"/users/settings")}
    end
  end

  def mount(params, session, socket), do: mount_form(params, session, socket)

  defp mount_form(_params, session, socket) do
    changeset = Accounts.change_user_email(%User{}, %{}, validate_unique: false)

    client_ip = GamendWeb.LiveHelpers.client_ip(socket, session)

    {:ok,
     socket
     |> assign(:page_title, gettext("Register"))
     |> assign(:client_ip, client_ip)
     # Where a guest goes once registered (`after_registration/1`).
     |> assign(:return_to, session["user_return_to"])
     |> assign_form(changeset), temporary_assigns: [form: nil]}
  end

  event("save", user: {:schema, Gamend.Accounts.User})
  @impl true
  def handle_event("save", %{"user" => user_params} = params, socket) do
    with :ok <- GamendWeb.LiveHelpers.check_rate_limit(socket.assigns.client_ip, :auth),
         :ok <- GamendWeb.LiveHelpers.check_captcha(socket, params) do
      do_save(user_params, socket)
    else
      {:error, %Phoenix.LiveView.Socket{} = socket} ->
        {:noreply, socket}

      {:error, _retry_after} ->
        {:noreply,
         put_flash(socket, :error, gettext("Too many attempts. Please try again later."))}
    end
  end

  event("validate", user: {:schema, Gamend.Accounts.User})

  def handle_event("validate", %{"user" => user_params}, socket) do
    # The keystroke path skips the uniqueness query — see
    # `Accounts.change_user_registration_for_validation/2` for why. `save`
    # below uses the checking form.
    changeset =
      %User{}
      |> Accounts.change_user_registration_for_validation(user_params)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  # A guest's account is the one they just registered, with everything they
  # did, and they are still signed in to it: back to the page that sent them
  # here (`UserAuth.store_return_to/2`). Anyone else logs in once the email
  # is confirmed.
  defp after_registration(%{assigns: %{return_to: path, current_scope: scope}} = socket)
       when is_binary(path) do
    if Scope.user(scope),
      do: redirect(socket, to: path),
      else: push_navigate(socket, to: ~p"/users/log_in")
  end

  defp after_registration(socket), do: push_navigate(socket, to: ~p"/users/log_in")

  # A guest's email goes on the account they already have, which keeps what
  # they did; anyone else gets a new account.
  defp register(socket, user_params, notifier) do
    url_fun = fn t -> url(~p"/users/confirm/#{t}") end

    case Scope.user(socket.assigns[:current_scope]) do
      %User{} = user ->
        Accounts.upgrade_anonymous_user_and_deliver(user, user_params, url_fun, notifier)

      nil ->
        Accounts.register_user_and_deliver(user_params, url_fun, notifier)
    end
  end

  defp do_save(user_params, socket) do
    notifier =
      Application.get_env(:gamend_web, :user_notifier, Gamend.Accounts.UserNotifier)

    case register(socket, user_params, notifier) do
      {:ok, user} ->
        # Check if this is the first user (admin users are auto-created as first user)
        is_first_user = user.is_admin

        if is_first_user do
          # First user: registered confirmed, and logged in straight away.
          # Generate a magic link token for auto-login
          {token, user_token} = UserToken.build_email_token(user, TokenContext.login())
          Repo.insert!(user_token)

          # Redirect to login with the token (will auto-login the confirmed user)
          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("Success.")
           )
           |> push_navigate(to: ~p"/users/log_in/#{token}")}
        else
          # Not the first user: the confirmation email is queued and goes out
          # in the background. Inform the user to check their inbox.
          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("Account created. Check your email for a link to confirm it.")
           )
           |> after_registration()}
        end

      {:error, %Ecto.Changeset{} = changeset} ->
        others = Accounts.drop_email_taken(changeset)

        if Accounts.email_taken?(changeset) and others.valid? do
          # Answered as a free address is, and its owner gets an email: saying
          # "taken" tells anyone who asks which addresses have accounts.
          Accounts.notify_existing_account(
            user_params["email"],
            &url(~p"/users/confirm/#{&1}"),
            &url(~p"/users/log_in/#{&1}"),
            notifier
          )

          {:noreply,
           socket
           |> put_flash(
             :info,
             gettext("Account created. Check your email for a link to confirm it.")
           )
           |> after_registration()}
        else
          {:noreply, socket |> assign(check_errors: true) |> assign_form(others)}
        end

      {:error, reason} ->
        # A `before_user_register` plugin refused the sign-up (the email is
        # queued, so it cannot fail here). Keep the form open.
        require Logger
        Logger.error("register_user_and_deliver failed: #{inspect(reason)}")

        changeset = Accounts.change_user_registration(%User{}, user_params)

        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext("Failed")
         )
         |> assign(check_errors: true)
         |> assign_form(Map.put(changeset, :action, :insert))}
    end
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: FormName.user())
    assign(socket, form: form)
  end
end
