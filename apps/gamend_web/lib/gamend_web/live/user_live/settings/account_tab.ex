defmodule GamendWeb.UserLive.Settings.AccountTab do
  @moduledoc """
  Account tab of the user settings page: template, events, and helpers for
  email/password/display-name management, the avatar (an uploaded picture,
  or one of the site's icons, `Gamend.Icons`), provider linking, and account
  deletion.
  """

  use GamendWeb, :html
  use GamendWeb.LiveEvents
  import Phoenix.LiveView

  alias Gamend.Accounts
  alias Gamend.Accounts.EmailCode
  alias Gamend.Accounts.User
  alias Gamend.OAuth.AuthProvider
  alias Gamend.OAuth.Providers
  alias Gamend.Storage
  alias GamendWeb.AvatarForm
  alias GamendWeb.Features
  alias GamendWeb.LiveHelpers
  alias GamendWeb.UserLive.Settings.EmailCodeDialog
  alias GamendWeb.UserLive.Settings.Shared

  require GamendWeb.UserLive.Settings.SettingsTab, as: SettingsTab
  require Gamend.Storage.StoragePrefix, as: StoragePrefix
  require Gamend.Accounts.DeletedBy, as: DeletedBy
  require Gamend.Accounts.DeletionReason, as: DeletionReason

  def assign_defaults(socket, user) do
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket
    |> assign(:current_email, user.email)
    |> assign(:email_form, to_form(email_changeset))
    |> assign(:display_form, to_form(Accounts.change_user_display_name(user)))
    |> assign(:username_form, to_form(Accounts.change_username(user)))
    |> assign(:password_form, to_form(password_changeset))
    |> assign(:trigger_submit, false)
    |> assign(:email_code_required, Accounts.email_code_required?(user))
    # The code a form posts on, checked and not yet spent.
    |> assign(:email_code, "")
    |> assign(:link_provider, nil)
    |> assign(:image_uploads, Features.enabled?(:user_image_uploads))
    |> assign(:can_upload_avatar, can_upload_avatar?(user))
    # A host's own page of pictures in place of the icons (`Gamend.Avatars`).
    |> assign(:avatar_picker, avatar_picker())
    |> assign(:avatar_form, avatar_form(user))
    |> allow_avatar_upload(user)
  end

  # No upload config means no file reaches the server, whatever a client sends.
  defp allow_avatar_upload(socket, user) do
    if can_upload_avatar?(user) do
      allow_upload(socket, :avatar,
        accept: ~w(.png .jpg .jpeg .webp .gif),
        max_entries: 1,
        max_file_size: Gamend.Limits.get(:max_upload_bytes)
      )
    else
      socket
    end
  end

  defp avatar_picker do
    case Gamend.Avatars.picker() do
      nil -> nil
      path -> GamendWeb.HostLayouts.localized_href(path, GamendWeb.HostLayouts.current_locale())
    end
  end

  defp can_upload_avatar?(user) do
    Features.enabled?(:user_image_uploads) and Accounts.can_upload_avatar?(user)
  end

  def tab(assigns) do
    ~H"""
    <%!-- Account tab --%>
    <div :if={@settings_tab == SettingsTab.account()}>
      <div class="mt-6 grid grid-cols-1 md:grid-cols-2 gap-6">
        <div class="card bg-base-200 p-4 rounded-lg">
          <div class="font-semibold">{gettext("Account")}</div>

          <%!-- A file or one of the site's icons, shown here as it will be and
                kept by Save. --%>
          <.form
            for={@avatar_form}
            id="avatar_form"
            phx-change="validate_avatar"
            phx-submit="save_avatar"
            data-unsaved={avatar_unsaved?(@user, @avatar_form, @can_upload_avatar && @uploads.avatar)}
            class="mt-3 space-y-3"
          >
            <div class="flex items-center gap-4">
              <%= if @can_upload_avatar && @uploads.avatar.entries != [] do %>
                <.live_img_preview
                  :for={entry <- @uploads.avatar.entries}
                  entry={entry}
                  data-icon-backdrop
                  class="w-16 h-16 shrink-0 rounded-full bg-base-300 object-cover"
                />
              <% else %>
                <.player_avatar user={avatar_preview(@user, @avatar_form)} class="size-16" />
              <% end %>
              <p :if={@image_uploads && !@can_upload_avatar} class="text-xs text-muted max-w-xs">
                {gettext("Link an email or a sign-in provider to set a custom avatar.")}
              </p>
              <div :if={@can_upload_avatar} class="min-w-0 space-y-2">
                <.file_drop
                  upload={@uploads.avatar}
                  input_class="file-input file-input-sm file-input-bordered w-full max-w-xs"
                />
                <%!-- The native file input clears its label on re-render, so
                      the file shows here. --%>
                <div
                  :for={entry <- @uploads.avatar.entries}
                  class="flex items-center gap-2 text-xs"
                >
                  <span class="truncate max-w-[10rem]">{entry.client_name}</span>
                  <button
                    type="button"
                    phx-click="cancel_avatar"
                    phx-value-ref={entry.ref}
                    class="btn btn-ghost btn-xs"
                    aria-label={gettext("Remove selected file")}
                  >
                    <.icon name="hero-x-mark-solid" class="w-3 h-3" />
                  </button>
                  <span :if={upload_errors(@uploads.avatar, entry) != []} class="text-error">
                    {gettext("File is too large or not a supported image.")}
                  </span>
                </div>
              </div>
            </div>

            <.icon_picker
              :if={!@avatar_picker}
              field={avatar_icon_field(@avatar_form)}
              label={gettext("Icon")}
              on_pick={@can_upload_avatar && drop_avatar_file(@uploads.avatar)}
            />

            <.link :if={@avatar_picker} navigate={@avatar_picker} class="btn btn-surface btn-sm">
              <.icon name="hero-photo-solid" class="size-4" />
              {gettext("Change")}
            </.link>

            <.button
              :if={!@avatar_picker or @can_upload_avatar}
              id="avatar_save"
              variant="primary"
              disabled={!avatar_unsaved?(@user, @avatar_form, @can_upload_avatar && @uploads.avatar)}
              phx-disable-with={gettext("Saving...")}
            >
              {gettext("Save")}
            </.button>
          </.form>

          <div class="text-sm mt-2 space-y-1 text-muted">
            <div><strong>{gettext("ID")}:</strong> {@user.id}</div>
            <div><strong>{gettext("Email")}:</strong> {@current_email}</div>

            <.form
              for={@username_form}
              id="username_form"
              phx-change="validate_username"
              phx-submit="update_username"
              data-unsaved={unsaved?(@username_form)}
            >
              <.input
                field={@username_form[:username]}
                type="text"
                label={gettext("Username")}
                required
              />
              <.button variant="primary" phx-disable-with={gettext("Saving...")}>
                {gettext("Save")}
              </.button>
            </.form>

            <.form
              for={@display_form}
              id="display_form"
              phx-change="validate_display_name"
              phx-submit="update_display_name"
              data-unsaved={unsaved?(@display_form)}
            >
              <.input
                field={@display_form[:display_name]}
                type="text"
                label={gettext("Name")}
                required
              />
              <.button variant="primary" phx-disable-with={gettext("Saving...")}>
                {gettext("Save")}
              </.button>
            </.form>

            <.form
              for={@email_form}
              id="email_form"
              phx-submit="update_email"
              phx-change="validate_email"
              data-unsaved={unsaved?(@email_form)}
            >
              <.input
                field={@email_form[:email]}
                type="email"
                label={gettext("Email")}
                autocomplete="username"
                required
              />
              <.button variant="primary" phx-disable-with={gettext("Loading...")}>
                {gettext("Save")}
              </.button>
            </.form>
          </div>
        </div>

        <div class="card bg-base-200 p-4 rounded-lg">
          <div class="font-semibold">{gettext("Password")}</div>

          <.form
            for={@password_form}
            id="password_form"
            action={~p"/users/update_password"}
            method="post"
            phx-change="validate_password"
            phx-submit="update_password"
            phx-trigger-action={@trigger_submit}
          >
            <input
              name={@password_form[:email].name}
              type="hidden"
              id="hidden_user_email"
              autocomplete="username"
              value={@current_email}
            />
            <input
              name="email_code"
              type="hidden"
              id="password_email_code"
              value={@email_code}
            />
            <.input
              field={@password_form[:password]}
              type="password"
              label={gettext("Password")}
              autocomplete="new-password"
              required
            />
            <.input
              field={@password_form[:password_confirmation]}
              type="password"
              label={gettext("Confirm password")}
              autocomplete="new-password"
            />
            <.button variant="primary" phx-disable-with={gettext("Saving...")}>
              {gettext("Save")}
            </.button>
          </.form>
        </div>
      </div>

      <div class="card bg-base-200 p-4 rounded-lg mt-6">
        <div class="font-semibold">{gettext("Account")}</div>
        <%!-- Posted once the code is entered, in a body: a URL is logged and
              copied. --%>
        <.form
          :if={@email_code_required}
          for={%{}}
          id="link-provider-form"
          action={~p"/users/link_provider"}
          method="post"
          phx-trigger-action={@link_provider != nil}
        >
          <input type="hidden" name="email_code" id="link_email_code" value={@email_code} />
          <input type="hidden" name="provider" id="link_provider_name" value={@link_provider} />
        </.form>
        <div class="mt-2 grid grid-cols-1 md:grid-cols-2 gap-4">
          <% provider_count =
            Enum.count(
              [
                @user.discord_id,
                @user.apple_id,
                @user.google_id,
                @user.facebook_id,
                @user.github_id,
                @user.steam_id
              ],
              fn v ->
                v && v != ""
              end
            ) %>

          <div
            :for={{provider, linked_id} <- provider_rows(@user)}
            class="flex items-center justify-between"
          >
            <div>
              <strong>{provider_name(provider)}</strong>
              <div class="text-sm text-muted">
                {if linked_id, do: gettext("Linked"), else: gettext("Not linked")}
              </div>
            </div>
            <div class="flex items-center gap-2">
              <%= cond do %>
                <% linked_id && provider_count > 1 -> %>
                  <button
                    phx-click="unlink_provider"
                    phx-value-provider={provider}
                    class="btn btn-surface btn-sm"
                  >
                    <.icon name="hero-trash-solid" class="size-4" />
                    {gettext("Remove")}
                  </button>
                <% linked_id -> %>
                  <button class="btn btn-disabled btn-sm" disabled aria-disabled>
                    <.icon name="hero-trash-solid" class="size-4" />
                    {gettext("Remove")}
                  </button>
                <% @email_code_required -> %>
                  <button
                    id={"link-provider-#{provider}"}
                    type="button"
                    phx-click="link_provider"
                    phx-value-provider={provider}
                    class="btn btn-primary btn-sm"
                  >
                    <.icon name="hero-link-solid" class="size-4" />
                    {gettext("Link")}
                  </button>
                <% true -> %>
                  <.link href={"/auth/#{provider}"} class="btn btn-primary btn-sm">
                    <.icon name="hero-link-solid" class="size-4" />
                    {gettext("Link")}
                  </.link>
              <% end %>
            </div>
          </div>
        </div>
      </div>

      <div class="card bg-base-200 p-4 rounded-lg mt-6">
        <div class="font-semibold">{gettext("Metadata")}</div>
        <div class="text-sm mt-2 font-mono text-xs bg-base-300 p-3 rounded-lg overflow-auto text-muted">
          <pre phx-no-curly-interpolation><%= Jason.encode!(@user.metadata || %{}, pretty: true) %></pre>
        </div>
      </div>

      <div class="card bg-error/10 border-error p-4 rounded-lg mt-6">
        <div class="font-semibold text-error">{gettext("Danger zone")}</div>
        <div class="text-sm mt-2 text-muted">
          <.link
            href={~p"/data_deletion"}
            class="link link-primary"
          >
            {gettext("Read data deletion instructions")}
          </.link>
        </div>
        <form id="delete-account-form" phx-submit="delete_user" class="mt-4 space-y-3">
          <.input
            type="select"
            id="delete-account-reason"
            name="reason"
            value=""
            label={gettext("Why are you leaving? (optional)")}
            prompt={gettext("Choose a reason")}
            options={deletion_reason_options()}
          />
          <button
            id="delete-account-button"
            type="submit"
            class="btn btn-error"
            data-confirm={delete_confirmation(Accounts.deletion_grace_days())}
          >
            <.icon name="hero-trash-solid" class="size-5" />
            {gettext("Delete account")}
          </button>
        </form>
      </div>
    </div>

    <%!-- Friends tab --%>
    """
  end

  event("validate_email", user: {:schema, Gamend.Accounts.User})

  def handle_event("validate_email", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    email_form =
      user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  event("update_email", user: {:schema, Gamend.Accounts.User})

  def handle_event("update_email", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)
    changeset = Accounts.change_user_email(user, user_params)
    sent = gettext("Check your new email address for a link to confirm the change.")

    # The same answer for an address another account has, and no email:
    # refusing would tell any account which addresses have one.
    taken? = Accounts.email_taken?(changeset) and Accounts.drop_email_taken(changeset).valid?

    with {:valid, true} <- {:valid, changeset.valid? or taken?},
         {:recent, true} <- {:recent, signed_in_lately?(user)} do
      {:noreply,
       EmailCodeDialog.approve(socket, fn socket, code ->
         with :ok <- Accounts.verify_email_code(user, code) do
           if not taken?, do: send_email_change(user, changeset)
           {:ok, email_sent(socket, user, sent)}
         end
       end)}
    else
      {:valid, false} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}

      {:recent, false} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Log in again to change your email."))
         |> redirect(to: ~p"/users/log_in?return_to=/users/settings")}
    end
  end

  event("validate_display_name", user: {:schema, Gamend.Accounts.User})

  def handle_event("validate_display_name", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    display_form =
      user
      |> Accounts.change_user_display_name(user_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, display_form: display_form)}
  end

  event("update_display_name", user: {:schema, Gamend.Accounts.User})

  def handle_event("update_display_name", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    case Accounts.update_user_display_name(user, user_params) do
      {:ok, updated_user} ->
        updated_scope = socket.assigns.current_scope

        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign(:user, updated_user)
         |> assign(:current_scope, updated_scope)
         |> assign(:display_form, to_form(Accounts.change_user_display_name(updated_user)))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, display_form: to_form(changeset, action: :insert))}

      # The `before_user_update` hook refusing, as for the username below.
      {:error, reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           LiveHelpers.failure_message(gettext("Not allowed"), {:hook_rejected, reason})
         )}
    end
  end

  event("validate_username", user: {:schema, Gamend.Accounts.User})

  def handle_event("validate_username", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    username_form =
      user
      |> Accounts.change_username(user_params)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, username_form: username_form)}
  end

  event("update_username", user: {:schema, Gamend.Accounts.User})

  def handle_event("update_username", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    case Accounts.update_username(user, user_params) do
      {:ok, updated_user} ->
        updated_scope = socket.assigns.current_scope

        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign(:user, updated_user)
         |> assign(:current_scope, updated_scope)
         |> assign(:username_form, to_form(Accounts.change_username(updated_user)))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, username_form: to_form(changeset, action: :insert))}

      # Anything else is the `before_user_update` hook refusing: its own words
      # when it gave a string, a plain refusal otherwise.
      {:error, reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           LiveHelpers.failure_message(gettext("Not allowed"), {:hook_rejected, reason})
         )}
    end
  end

  event("validate_avatar")
  # What is picked, drawn and not kept: Save keeps it. A reconnect sends this
  # too, with no icon when none was lit.
  def handle_event("validate_avatar", params, socket) do
    form = avatar_form(Shared.current_user(socket), Map.get(params, "avatar_icon", %{}))
    {:noreply, assign(socket, :avatar_form, form)}
  end

  event("cancel_avatar", ref: :string)

  # Only an entry the upload holds: another ref (a stale tab, an event sent
  # by hand) made `cancel_upload/3` raise.
  def handle_event("cancel_avatar", %{"ref" => ref}, socket) do
    if Enum.any?(socket.assigns.uploads.avatar.entries, &(&1.ref == ref)),
      do: {:noreply, cancel_upload(socket, :avatar, ref)},
      else: {:noreply, socket}
  end

  event("save_avatar")
  # The file picked, which beats an icon; else the icon picked.
  def handle_event("save_avatar", params, socket) do
    user = Shared.current_user(socket)

    case avatar_entries(socket) do
      {[], []} -> save_avatar_icon(socket, user, Map.get(params, "avatar_icon", %{}))
      {[entry], []} -> save_avatar_file(socket, user, entry)
      {_done, _refused} -> {:noreply, put_flash(socket, :error, avatar_file_error())}
    end
  end

  event("validate_password", user: {:schema, Gamend.Accounts.User})

  def handle_event("validate_password", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    password_form =
      user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  event("update_password", user: {:schema, Gamend.Accounts.User})

  def handle_event("update_password", %{"user" => user_params}, socket) do
    user = Shared.current_user(socket)

    case Accounts.change_user_password(user, user_params) do
      %{valid?: true} = changeset ->
        post = fn socket, code ->
          assign(socket,
            trigger_submit: true,
            email_code: code || "",
            password_form: to_form(changeset)
          )
        end

        # An old sign-in is refused by the POST, so it is not asked for a code.
        if Accounts.sudo_mode?(user),
          do: {:noreply, EmailCodeDialog.approve(socket, &post_checked(user, post, &1, &2))},
          else: {:noreply, post.(socket, nil)}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  event("link_provider", provider: {:in, AuthProvider.all()})

  def handle_event("link_provider", %{"provider" => provider}, socket) do
    post = fn socket, code ->
      assign(socket, link_provider: provider, email_code: code || "")
    end

    user = Shared.current_user(socket)
    {:noreply, EmailCodeDialog.approve(socket, &post_checked(user, post, &1, &2))}
  end

  event("unlink_provider", provider: {:in, AuthProvider.all()})

  def handle_event("unlink_provider", %{"provider" => provider}, socket) do
    user = Shared.current_user(socket)
    provider_atom = String.to_existing_atom(provider)

    case Accounts.unlink_provider(user, provider_atom) do
      {:ok, user} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign(:user, user)}

      {:error, :last_provider} ->
        {:noreply, put_flash(socket, :error, gettext("Failed"))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed"))}
    end
  end

  event("delete_user", reason: {:optional, {:or_blank, {:in, DeletionReason.all()}}})

  def handle_event("delete_user", params, socket) do
    user = Shared.current_user(socket)

    case Accounts.request_deletion(user, params["reason"]) do
      {:ok, :deleted} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> redirect(external: ~p"/")}

      {:ok, {:scheduled, _user, expired_tokens}} ->
        GamendWeb.UserAuth.disconnect_sessions(expired_tokens)

        {:noreply,
         socket
         |> put_flash(
           :info,
           ngettext(
             "Your account will be deleted in %{count} day. Sign in before then to keep it.",
             "Your account will be deleted in %{count} days. Sign in before then to keep it.",
             Accounts.deletion_grace_days()
           )
         )
         |> redirect(external: ~p"/")}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, gettext("Failed"))}
    end
  end

  event("delete_conflicting_account")

  def handle_event("delete_conflicting_account", _params, socket) do
    # The target is the conflict resolved at mount, never an id from the event.
    # A LiveView event payload is client-controlled, so trusting the id in it
    # let any signed-in user delete any account without a password.
    case socket.assigns[:conflict_user] do
      %Accounts.User{} = other_user ->
        handle_delete_conflicting_account(socket, Shared.current_user(socket), other_user)

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Not found"))}
    end
  end

  # As `GamendWeb.UserSessionController.update_password/2` asks of a password:
  # a remembered session is weeks old, and the email is how the password is
  # reset. A guest has no way to sign in again and no email to lose.
  defp signed_in_lately?(user), do: User.anonymous?(user) or Accounts.sudo_mode?(user)

  # Only checked here: the request the form makes spends the code.
  defp post_checked(user, post, socket, code) do
    with :ok <- EmailCode.check(user, code), do: {:ok, post.(socket, code)}
  end

  defp send_email_change(user, changeset) do
    Accounts.deliver_user_update_email_instructions(
      Ecto.Changeset.apply_action!(changeset, :insert),
      user.email,
      &url(~p"/users/settings/confirm_email/#{&1}")
    )
  end

  defp email_sent(socket, user, message) do
    socket
    |> put_flash(:info, message)
    |> assign(:email_form, to_form(Accounts.change_user_email(user, %{}, validate_unique: false)))
  end

  defp avatar_entries(%{assigns: %{can_upload_avatar: true}} = socket),
    do: uploaded_entries(socket, :avatar)

  defp avatar_entries(_socket), do: {[], []}

  defp avatar_file_error, do: gettext("File is too large or not a supported image.")

  # One of the site's icons as the avatar (`Accounts.pick_avatar_icon/3`, as a
  # client sets one), only when it is another than the one stored.
  defp save_avatar_icon(socket, user, picked) do
    url = avatar_form(user, picked)[:profile_url].value

    if Gamend.Icons.name(url) && url != user.profile_url do
      case Accounts.pick_avatar_icon(user, Gamend.Icons.name(url), Gamend.Icons.color(url)) do
        {:ok, updated} ->
          {:noreply, avatar_saved(socket, updated)}

        {:error, reason} ->
          {:noreply,
           put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
      end
    else
      {:noreply, socket}
    end
  end

  # Asked again: the switch may have closed since the page opened.
  defp save_avatar_file(socket, user, entry) do
    if can_upload_avatar?(user) do
      save_avatar(socket, user, entry)
    else
      {:noreply,
       socket
       |> cancel_upload(:avatar, entry.ref)
       |> put_flash(:error, gettext("Avatar uploads are not available."))}
    end
  end

  # The navbar reads its user via `Scope.user/1`, which re-fetches by id;
  # `update_user_avatar` invalidated the cache, and the page's `nav_key`
  # moving with the avatar redraws it, without touching the scope.
  defp avatar_saved(socket, updated) do
    socket
    |> put_flash(:info, gettext("Avatar updated."))
    |> assign(:user, updated)
    |> assign(:avatar_form, avatar_form(updated))
  end

  defp save_avatar(socket, user, entry) do
    upload =
      consume_uploaded_entry(socket, entry, fn %{path: path} ->
        data = File.read!(path)

        # `accept:` only screens the filename and the browser-declared type. Take
        # the extension from what the bytes actually are, so nothing but a real
        # image is ever stored under an image extension.
        case Storage.sniff_content_type(data) do
          nil ->
            {:ok, :not_an_image}

          content_type ->
            key =
              Storage.build_key(
                StoragePrefix.avatars(),
                user.id,
                Storage.extension_for(content_type)
              )

            {:ok, _} = Storage.put(key, data, content_type: content_type)
            {:ok, {:stored, key}}
        end
      end)

    case upload do
      :not_an_image ->
        {:noreply, put_flash(socket, :error, gettext("That file is not a valid image."))}

      {:stored, key} ->
        case Accounts.set_uploaded_avatar(user, key) do
          {:ok, updated} ->
            {:noreply, avatar_saved(socket, updated)}

          # The `before_user_update` hook refusing says why in its own words.
          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               LiveHelpers.failure_message(gettext("Could not update avatar."), reason)
             )}
        end
    end
  end

  defp avatar_form(user, picked \\ %{}), do: AvatarForm.form(user, picked)

  defp avatar_icon_field(form), do: AvatarForm.field(form)

  defp avatar_preview(user, form), do: %{user | profile_url: form[:profile_url].value}

  defp avatar_unsaved?(user, form, upload) do
    unsaved?(form, upload) or form[:profile_url].value != (User.public_avatar_url(user) || "")
  end

  # An icon clicked with a file picked means the icon: the file beats it at Save.
  defp drop_avatar_file(%{entries: [%{ref: ref} | _]}),
    do: JS.push("cancel_avatar", value: %{ref: ref})

  defp drop_avatar_file(_upload), do: nil

  @doc """
  The pending OAuth link conflict for this session, as `{conflict_user, provider}`.

  A conflict exists only when `GamendWeb.AuthController` proved one: the caller
  completed a provider callback and that provider identity was already linked to
  another account. It is recorded in the session there, so the id can never be
  supplied by the reader.

  Re-validated on every mount, because the session outlives the situation: the
  other account may since have unlinked the provider, been deleted, or turned out
  to be the caller's own. Anything that no longer holds resolves to no conflict.
  """
  @spec resolve_link_conflict(map(), Accounts.User.t() | nil) ::
          {Accounts.User.t() | nil, String.t() | nil}
  def resolve_link_conflict(session, current_user)

  def resolve_link_conflict(
        %{"oauth_link_conflict" => %{"provider" => provider, "user_id" => user_id}},
        %Accounts.User{} = current_user
      )
      when is_binary(provider) and is_binary(user_id) do
    with true <- provider in Enum.map(Providers.all(), &to_string/1),
         %Accounts.User{} = other <- Accounts.get_user(user_id),
         true <- other.id != current_user.id,
         # Still claiming the identity we were blocked on.
         linked_id when is_binary(linked_id) <- linked_provider_id(other, provider) do
      {other, provider}
    else
      _ -> {nil, nil}
    end
  end

  def resolve_link_conflict(_session, _current_user), do: {nil, nil}

  # Deletion is allowed only for an account that is *nothing but* the provider
  # identity the caller has just proven they control: no password, no device
  # credential, and no second provider. Such a row is an orphan holding an
  # identity that is demonstrably the caller's.
  #
  # Anything else is a real account that merely shares one identity, and the
  # answer there is to sign in to it and unlink — never to let one party delete
  # another's account, their stored objects, KV entries and wallet along with it.
  defp handle_delete_conflicting_account(socket, current, other_user) do
    cond do
      other_user.id == current.id ->
        {:noreply, put_flash(socket, :error, gettext("Failed"))}

      orphaned_provider_account?(other_user) ->
        perform_conflicting_account_deletion(socket, other_user)

      true ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext(
             "That account has its own sign-in method. Sign in to it and unlink the provider there."
           )
         )}
    end
  end

  defp orphaned_provider_account?(%Accounts.User{} = user) do
    linked_providers =
      Providers.all()
      |> Enum.map(&linked_provider_id(user, &1))
      |> Enum.count(&is_binary/1)

    is_nil(user.hashed_password) and user.device_id in [nil, ""] and linked_providers <= 1
  end

  defp perform_conflicting_account_deletion(socket, user) do
    case Accounts.delete_user(user, DeletedBy.orphan()) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign(:conflict_user, nil)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Failed"))}
    end
  end

  # In the order a player most often means them; "Something else" last.
  defp deletion_reason_options do
    [
      {gettext("Not using it anymore"), DeletionReason.not_using()},
      {gettext("Not what I expected"), DeletionReason.not_for_me()},
      {gettext("Switched to another app"), DeletionReason.other_app()},
      {gettext("Bugs or problems"), DeletionReason.problems()},
      {gettext("Privacy concerns"), DeletionReason.privacy()},
      {gettext("Something else"), DeletionReason.other()}
    ]
  end

  defp delete_confirmation(0),
    do: gettext("Delete your account permanently? This cannot be undone.")

  defp delete_confirmation(days) do
    ngettext(
      "Delete your account? It will be deleted in %{count} day, and signing in before then keeps it.",
      "Delete your account? It will be deleted in %{count} days, and signing in before then keeps it.",
      days
    )
  end

  # Rows in the Account card: every linked provider (a disabled one must stay
  # unlinkable) plus every enabled one.
  # Brand names: never translated. `capitalize/1` covers every provider but
  # the one with a capital in the middle.
  defp provider_name(:github), do: "GitHub"
  defp provider_name(provider), do: provider |> Atom.to_string() |> String.capitalize()

  defp provider_rows(user) do
    Providers.all()
    |> Enum.map(&{&1, linked_provider_id(user, &1)})
    |> Enum.filter(fn {provider, linked_id} ->
      linked_id || Providers.enabled?(provider)
    end)
  end

  defp linked_provider_id(user, provider) do
    case Map.fetch!(user, :"#{provider}_id") do
      value when value in [nil, ""] -> nil
      value -> value
    end
  end
end
