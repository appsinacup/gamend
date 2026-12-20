defmodule GamendWeb.Api.V1.MeController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Gamend.Accounts
  alias Gamend.Accounts.DeletionReason
  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias GamendWeb.Auth.EmailCode
  alias GamendWeb.Auth.Tokens
  alias GamendWeb.AvatarForm
  alias GamendWeb.Schemas

  alias GamendWeb.Schemas.{
    AvatarIconLitResponse,
    AvatarIconsResponse,
    CurrentUserResponse,
    OkResponse,
    SessionResponse,
    UploadTicketResponse
  }

  alias GamendWeb.Serializers
  alias GamendWeb.Uploads
  alias OpenApiSpex.Schema

  require Gamend.Storage.StoragePrefix, as: StoragePrefix

  tags(["Users"])

  operation(:show,
    operation_id: "get_current_user",
    summary: "Return current user info",
    description: "Returns the current authenticated user's basic information.",
    security: [%{"authorization" => []}],
    responses: [
      ok: {"User info", "application/json", CurrentUserResponse},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def show(conn, _params) do
    # Guardian pipeline has already authenticated and loaded the user
    # into current_scope via AssignCurrentScope plug
    case Scope.user(conn.assigns.current_scope) do
      %User{} = user ->
        reply_data(conn, current_user(user))

      _ ->
        reply_error(conn, :unauthorized, "not_authenticated")
    end
  end

  operation(:update_password,
    operation_id: "update_current_user_password",
    summary: "Update current user password",
    request_body: {
      "New password payload",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          password: %Schema{type: :string},
          current_password: %Schema{
            type: :string,
            description: "Required when the account already has a password."
          },
          email_code: EmailCode.schema()
        },
        required: [:password]
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Password updated", "application/json", CurrentUserResponse},
      unprocessable_entity: Schemas.error("Validation failed, or wrong_code"),
      unauthorized: Schemas.error("Not authenticated, or wrong current password"),
      forbidden: EmailCode.required_response(),
      too_many_requests: EmailCode.locked_response()
    ]
  )

  def update_password(conn, %{"password" => _} = params) do
    user = Scope.user(conn.assigns.current_scope)

    if password_change_authorized?(user, params) do
      # A password the account would refuse is said first, so it costs no code.
      case Accounts.change_user_password(user, params, hash_password: false) do
        %{valid?: true} ->
          EmailCode.gate(conn, user, params, fn -> set_password(conn, user, params) end)

        changeset ->
          unprocessable(conn, %{changeset | action: :validate})
      end
    else
      reply_error(
        conn,
        :unauthorized,
        "invalid_current_password",
        "current_password is required and must match your existing password"
      )
    end
  end

  defp set_password(conn, user, params) do
    case Accounts.update_user_password(user, params) do
      {:ok, {user, _tokens}} -> reply_data(conn, current_user(user))
      {:error, changeset} -> unprocessable(conn, changeset)
    end
  end

  # Accounts with an existing password must prove it to change it (a stolen
  # access token must not be escalatable into a permanent password reset).
  # OAuth/device accounts with no password yet have none to prove; with
  # `auth.require_email_verification` on, the emailed code stands for both.
  defp password_change_authorized?(user, params) do
    if is_nil(user.hashed_password) do
      true
    else
      Gamend.Accounts.valid_password?(user, params["current_password"])
    end
  end

  operation(:request_email_code,
    operation_id: "request_current_user_email_code",
    summary: "Email a code that approves an account change",
    description:
      "Emails six digits to the account's current address. With " <>
        "`GAMEND_AUTH_REQUIRE_EMAIL_VERIFICATION` on, changing the email or the password and " <>
        "linking a provider or a device each take one as `email_code`, and answer " <>
        "`403 email_code_required` without it. A code works once, for " <>
        "`GAMEND_AUTH_MAGIC_LINK_MINUTES`. Answers `{ok: true}` also within a minute of the " <>
        "last one, when nothing more is sent.",
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Sent", "application/json", OkResponse},
      unauthorized: Schemas.error("Not authenticated"),
      forbidden: Schemas.error("The account has no confirmed email (email_not_confirmed)"),
      too_many_requests: EmailCode.locked_response()
    ]
  )

  def request_email_code(conn, _params) do
    case Accounts.request_email_code(Scope.user(conn.assigns.current_scope), notifier()) do
      :ok -> reply_ok(conn)
      {:error, reason} -> EmailCode.reply_refused(conn, reason)
    end
  end

  operation(:request_email_change,
    operation_id: "request_current_user_email_change",
    summary: "Ask to change the account's email",
    description:
      "The settings page's email Save for a client, a guest adding its first address too: " <>
        "the new address is emailed the page's link and six digits " <>
        "`confirm_current_user_email_change` takes, and the account's email changes only " <>
        "when one of them comes back. Answers `{ok: true}` also for an address another " <>
        "account has, which is sent nothing, and within a minute of the last ask, when " <>
        "nothing more is sent. An account with a password sends it as `current_password`.",
    request_body: {
      "New email",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          email: %Schema{type: :string, format: :email, description: "The new address"},
          current_password: %Schema{
            type: :string,
            description: "Required when the account has a password."
          },
          email_code: EmailCode.schema()
        },
        required: [:email],
        example: %{email: "new@example.com", current_password: "the password"}
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Sent, if there was anything to send", "application/json", OkResponse},
      unprocessable_entity:
        Schemas.error("An address the account refuses, or its own; or wrong_code"),
      unauthorized: Schemas.error("Not authenticated, or wrong current password"),
      forbidden: EmailCode.required_response(),
      too_many_requests: EmailCode.locked_response()
    ]
  )

  def request_email_change(conn, %{"email" => email} = params) when is_binary(email) do
    user = Scope.user(conn.assigns.current_scope)

    if password_change_authorized?(user, params) do
      # An address no account could have is said first, so it costs no code.
      case Accounts.change_user_email(user, %{"email" => email}, validate_unique: false) do
        %{valid?: true} ->
          EmailCode.gate(conn, user, params, fn -> send_email_change(conn, user, email) end)

        changeset ->
          unprocessable(conn, %{changeset | action: :validate})
      end
    else
      reply_error(
        conn,
        :unauthorized,
        "invalid_current_password",
        "current_password is required and must match your existing password"
      )
    end
  end

  defp send_email_change(conn, user, email) do
    case Accounts.request_user_email_change(
           user,
           %{"email" => email},
           &url(~p"/users/settings/confirm_email/#{&1}"),
           notifier()
         ) do
      :ok -> reply_ok(conn)
      {:error, changeset} -> unprocessable(conn, changeset)
    end
  end

  operation(:confirm_email_change,
    operation_id: "confirm_current_user_email_change",
    summary: "Change the account's email with the emailed code",
    description:
      "The six digits `request_current_user_email_change` emailed: the account takes the " <>
        "address they went to, and is confirmed. The change revokes the account's tokens, " <>
        "so the answer is a new session, as a sign-in's. Spaces and a dash in the code are " <>
        "ignored. A wrong, spent or expired code, or none asked for, answers " <>
        "`422 wrong_code`; wrong codes count toward the new address's sign-in lockout, " <>
        "and the one that locks it answers `429 account_locked` and voids the code.",
    request_body: {
      "Email change code",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          code: %Schema{type: :string, description: "The six digits from the email"}
        },
        required: [:code],
        example: %{code: "042137"}
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Changed: the new session", "application/json", SessionResponse},
      unprocessable_entity:
        Schemas.error("Wrong, spent or expired code (wrong_code), or the address taken"),
      unauthorized: Schemas.error("Not authenticated"),
      too_many_requests: Schemas.error("Too many wrong codes for this address (account_locked)")
    ]
  )

  def confirm_email_change(conn, %{"code" => code}) when is_binary(code) do
    case Accounts.update_user_email_by_code(Scope.user(conn.assigns.current_scope), code) do
      {:ok, user} ->
        reply_data(conn, Tokens.renew(user, Guardian.Plug.current_claims(conn)))

      {:error, %Ecto.Changeset{} = changeset} ->
        unprocessable(conn, changeset)

      {:error, {:locked, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> reply_error(
          :too_many_requests,
          "account_locked",
          "Too many wrong attempts. Ask for the change again."
        )

      # Not 401: the session is good, and a client renews on a 401.
      {:error, :invalid_code} ->
        reply_error(conn, :unprocessable_entity, "wrong_code", "Wrong or expired code")
    end
  end

  # The notifier the site's sign-up and the API's codes read, so every path
  # sends the same email.
  defp notifier,
    do: Application.get_env(:gamend_web, :user_notifier, Gamend.Accounts.UserNotifier)

  operation(:update_display_name,
    operation_id: "update_current_user_display_name",
    summary: "Update current user's display name",
    request_body: {
      "Display name payload",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          display_name: %Schema{type: :string}
        },
        required: [:display_name]
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Display name updated", "application/json", CurrentUserResponse},
      forbidden: Schemas.error("A game hook refused the change (rejected)"),
      unprocessable_entity: Schemas.error("Validation failed"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def update_display_name(conn, %{"display_name" => _} = params) do
    user = Scope.user(conn.assigns.current_scope)

    case Gamend.Accounts.update_user_display_name(user, params) do
      {:ok, user} ->
        reply_data(conn, current_user(user))

      {:error, %Ecto.Changeset{} = changeset} ->
        unprocessable(conn, changeset)

      # A `before_user_update` hook's veto: 403 `rejected`.
      {:error, reason} ->
        reply_reason(conn, reason)
    end
  end

  operation(:update_username,
    operation_id: "update_current_user_username",
    summary: "Update current user's username",
    description:
      "Sets the unique username handle. Lowercased on save; 3-32 letters or digits and " <>
        "non-consecutive . _ - separators, starting and ending on a letter or digit. Letters keep to " <>
        "one script, except that Latin mixes with Chinese, Japanese or Korean; a host may replace " <>
        "these rules. " <>
        "Answers 422 validation_failed when the username is malformed, and 409 " <>
        "validation_failed when another account already has it.",
    request_body: {
      "Username payload",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          username: %Schema{type: :string}
        },
        required: [:username]
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Username updated", "application/json", CurrentUserResponse},
      forbidden: Schemas.error("A game hook refused the change (rejected)"),
      conflict: Schemas.error("Another account has this username (validation_failed)"),
      unprocessable_entity: Schemas.error("Validation failed"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def update_username(conn, %{"username" => _} = params) do
    user = Scope.user(conn.assigns.current_scope)

    case Gamend.Accounts.update_username(user, params) do
      {:ok, user} ->
        reply_data(conn, current_user(user))

      # Taken is 409, as sign-up answers it; malformed is 422.
      {:error, %Ecto.Changeset{} = changeset} ->
        unprocessable_or_conflict(conn, changeset)

      # A `before_user_update` hook refusing the name (a reserved word,
      # profanity) said why in words or a code: the username's error, so the
      # player picks again. A veto of any other shape is 403 `rejected`.
      {:error, {:hook_rejected, reason}} when is_atom(reason) or is_binary(reason) ->
        user
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.add_error(:username, to_string(reason))
        |> then(&unprocessable(conn, &1))

      {:error, reason} ->
        reply_reason(conn, reason)
    end
  end

  operation(:avatar_upload_url,
    operation_id: "create_current_user_avatar_upload_url",
    summary: "Request an avatar upload ticket",
    description:
      "Returns an upload ticket. Upload the image bytes to `url` with `method`/`headers`, " <>
        "then confirm with `POST /me/avatar` using the returned `key`.",
    request_body: {
      "Upload metadata",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          content_type: %Schema{type: :string, example: "image/png"},
          filename: %Schema{type: :string, example: "avatar.png"}
        },
        required: [:content_type]
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Upload ticket", "application/json", UploadTicketResponse},
      unsupported_media_type:
        Schemas.error("Not an image type the server takes (unsupported_content_type)"),
      forbidden: Schemas.error("A guest may not upload one (anonymous_avatar_disabled)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def avatar_upload_url(conn, params) do
    user = Scope.user(conn.assigns.current_scope)

    if Accounts.can_upload_avatar?(user) do
      Uploads.ticket(
        conn,
        StoragePrefix.avatars(),
        user.id,
        "avatar",
        Uploads.content_type(params)
      )
    else
      avatar_forbidden(conn)
    end
  end

  # Refused at both ends: the ticket is where a well-behaved client stops, and
  # confirm is where an old ticket or a direct-to-S3 upload would otherwise slip
  # a stored object onto the account.
  defp avatar_forbidden(conn) do
    reply_error(conn, :forbidden, "anonymous_avatar_disabled")
  end

  operation(:set_avatar,
    operation_id: "set_current_user_avatar",
    summary: "Confirm an uploaded avatar",
    description: "Records a previously uploaded object (`key`) as the user's avatar.",
    request_body: {
      "Uploaded object key",
      "application/json",
      %Schema{type: :object, properties: %{key: %Schema{type: :string}}, required: [:key]}
    },
    security: [%{"authorization" => []}],
    responses:
      [
        ok: {"Avatar updated", "application/json", CurrentUserResponse},
        forbidden:
          Schemas.error(
            "The key is not under the user's avatars (key_not_owned), a guest may not " <>
              "upload one (anonymous_avatar_disabled), or a game hook refused the " <>
              "picture, which is deleted (rejected)"
          ),
        unauthorized: Schemas.error("Not authenticated")
      ] ++ Uploads.confirm_errors()
  )

  def set_avatar(conn, params) do
    user = Scope.user(conn.assigns.current_scope)

    if Accounts.can_upload_avatar?(user),
      do: do_set_avatar(conn, user, params),
      else: avatar_forbidden(conn)
  end

  defp do_set_avatar(conn, user, params) do
    key = params["key"]

    Uploads.confirm(conn, StoragePrefix.avatars(), user.id, key, fn _url ->
      case Accounts.set_uploaded_avatar(user, key) do
        {:ok, updated} -> reply_data(conn, current_user(updated))
        {:error, %Ecto.Changeset{} = changeset} -> unprocessable(conn, changeset)
        # A `before_user_update` hook's veto: 403 `rejected`.
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  operation(:avatar_icons,
    operation_id: "list_avatar_icons",
    summary: "The icons and colours an avatar is picked from",
    description:
      "The settings page's avatar picker: its icons (`key`, and `url`, the SVG on this " <>
        "server) and its colours (`key`, and `css`, what the site draws it with), in its " <>
        "order. `GET /me/avatar/icon` is what the caller's picker shows lit, " <>
        "`POST /me/avatar/icon` sets one. No session needed.",
    responses: [
      ok: {"Icons and colours", "application/json", AvatarIconsResponse}
    ]
  )

  # None where a host's own pictures replace them (`Gamend.Avatars.icons?/0`).
  def avatar_icons(conn, _params) do
    picks = if Gamend.Avatars.icons?(), do: Gamend.Icons.picks(), else: []

    reply_data(conn, %{
      icons: Enum.map(picks, &%{key: &1, url: Gamend.Icons.path(&1)}),
      colors: Enum.map(Gamend.Icons.colors(), &%{key: &1, css: Gamend.Icons.color_css(&1)})
    })
  end

  operation(:avatar_icon,
    operation_id: "get_current_user_avatar_icon",
    summary: "What the avatar picker shows lit",
    description:
      "The icon and the colour the settings page's avatar picker shows lit for the caller " <>
        "before they pick (`GamendWeb.AvatarForm.lit/1`, the page's own): `icon`, the one " <>
        "picked, else the account's own (`\"\"` with an uploaded picture shown), and " <>
        "`color`, the icon's, else the one an icon picked next takes (`\"\"` for none).",
    security: [%{"authorization" => []}],
    responses: [
      ok: {"The icon and colour lit", "application/json", AvatarIconLitResponse},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  def avatar_icon(conn, _params) do
    {icon, color} = conn.assigns.current_scope |> Scope.user() |> AvatarForm.lit()
    reply_data(conn, %{icon: icon || "", color: color || ""})
  end

  operation(:pick_avatar_icon,
    operation_id: "pick_current_user_avatar_icon",
    summary: "Make one of the site's icons the avatar",
    description:
      "Sets the avatar to an icon in a colour, as the settings page's Save does: " <>
        "`profile_url` becomes `/icons/<icon>.svg?color=<color>`, the uploaded pictures it " <>
        "replaces are deleted, and the user's connections hear `user_updated`. The icon " <>
        "already stored is answered as it is, nothing written. Any account may, a guest too.",
    request_body: {
      "The icon and its colour",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          icon: %Schema{type: :string, description: "One of `list_avatar_icons`' icon keys"},
          color: %Schema{
            type: :string,
            description: "One of its colour keys; left out or `\"\"` for none"
          }
        },
        required: [:icon]
      }
    },
    security: [%{"authorization" => []}],
    responses: [
      ok: {"Avatar updated", "application/json", CurrentUserResponse},
      forbidden: Schemas.error("A game hook refused the change (rejected)"),
      unauthorized: Schemas.error("Not authenticated"),
      unprocessable_entity:
        Schemas.error(
          "Not one of the icons (unknown_icon) or colours (unknown_color) offered, or no " <>
            "`icon` (validation_failed)"
        )
    ]
  )

  def pick_avatar_icon(conn, params) do
    user = Scope.user(conn.assigns.current_scope)

    case Accounts.pick_avatar_icon(user, params["icon"], params["color"]) do
      {:ok, updated} -> reply_data(conn, current_user(updated))
      {:error, %Ecto.Changeset{} = changeset} -> unprocessable(conn, changeset)
      {:error, reason} -> reply_reason(conn, reason)
    end
  end

  operation(:delete,
    operation_id: "delete_current_user",
    summary: "Delete current user",
    description:
      "Deletes the authenticated user's account. An account with a password sends " <>
        "it as `current_password`; a device or OAuth-only one sends nothing. When the " <>
        "server keeps a grace period (`GAMEND_AUTH_DELETION_GRACE_DAYS`), the account is " <>
        "instead scheduled for deletion that many days out and signed out everywhere; " <>
        "API sign-ins answer 403 `deletion_scheduled` until then, and signing in on the " <>
        "website keeps the account. An optional `reason`, one of a fixed list, is counted " <>
        "with the request and never kept with the account.",
    security: [%{"authorization" => []}],
    request_body: {
      "Current password, for an account that has one, and why the player leaves",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          current_password: %Schema{
            type: :string,
            format: :password,
            description: "The account's password"
          },
          reason: %Schema{
            type: :string,
            enum: DeletionReason.all(),
            description: "Why the player deletes the account, if they said: counted, never stored"
          }
        }
      },
      required: false
    },
    responses: [
      ok: {"Account deleted", "application/json", OkResponse},
      unauthorized: Schemas.error("Not authenticated, or wrong current password"),
      not_found: Schemas.error("Deleted meanwhile by another request (not_found)"),
      unprocessable_entity: Schemas.error("Validation failed")
    ]
  )

  def delete(conn, params) do
    user = Scope.user(conn.assigns.current_scope)

    # Deleting the account requires the password, when there is one.
    #
    # Changing a password already demands `current_password` on the reasoning
    # that a stolen access token must not become a permanent takeover — and
    # permanently destroying the account, its stored objects, KV entries and
    # wallet is the larger of the two actions. Accounts with no password (device
    # and OAuth-only) have nothing to prove, exactly as for setting one.
    if password_change_authorized?(user, params) do
      case Gamend.Accounts.request_deletion(user, params["reason"]) do
        {:ok, :deleted} ->
          reply_ok(conn)

        {:ok, {:scheduled, _user, expired_tokens}} ->
          GamendWeb.UserAuth.disconnect_sessions(expired_tokens)
          reply_ok(conn)

        # `not_found` (404) when another delete, an admin's or retention's,
        # took the account first; a changeset when the row refused the write.
        {:error, reason} ->
          reply_reason(conn, reason)
      end
    else
      reply_error(conn, :unauthorized, "invalid_current_password")
    end
  end

  defp current_user(%User{} = user), do: Serializers.serialize_current_user(user)
end
