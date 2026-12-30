defmodule Gamend.Accounts do
  @moduledoc ~S"""
  The Accounts context.

  ## Usage

      # Lookup by id or email
      user = Gamend.Accounts.get_user(123)
      user = Gamend.Accounts.get_user_by_email("me@example.com")

      # Update a user
      {:ok, user} = Gamend.Accounts.update_user(user, %{display_name: "NewName"})

      # Search (paginated) and count
      users = Gamend.Accounts.search_users("bob", page: 1, page_size: 25)
      count = Gamend.Accounts.count_search_users("bob")



  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @type password_error() :: :invalid_credentials | :email_not_confirmed | {:locked, pos_integer()}

  @doc ~S"""
    Whether `user`, as `Gamend.Accounts.Scope.user/1` resolves them (it carries
    when they signed in), may make the change. Spends the code it takes one of.
    
  """
  @spec approve_account_change(Gamend.Accounts.User.t(), String.t() | nil) ::
          :ok
          | {:error,
             :recent_sign_in_required
             | :email_code_required
             | :wrong_code
             | {:locked, pos_integer()}}
  def approve_account_change(_user, _code) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: 0

      _ ->
        raise "Gamend.Accounts.approve_account_change/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Attach a device_id to an existing user record. Returns {:ok, user} or
    {:error, changeset} if the device_id is already used.
    
  """
  @spec attach_device_to_user(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t()}
  def attach_device_to_user(_user, _device_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.attach_device_to_user/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Checks an email and password, counting failures per address
    (`Gamend.Accounts.LoginLockouts`).
    
    `{:error, {:locked, seconds}}` when the address is locked, before the
    password is looked at, and for the failure that locks it.
    
    `{:error, :email_not_confirmed}` for the right password on an account whose
    email was never confirmed: registering takes no password, so only a guest
    account given an email, or one registered when the API still took one, can
    have it. The password signs nobody in until the inbox's owner has confirmed
    it. It is answered only after the password matched, so it tells nothing to
    someone who does not know it.
    
  """
  @spec authenticate_by_password(String.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, password_error()}
  def authenticate_by_password(_email, _password) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.authenticate_by_password/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The storage key of the picture an avatar URL points at
    (`avatars/<id>/<file>`), nil when it is not one we store for user `id`: an
    icon, a provider's address, nothing.
    
  """
  @spec avatar_key(Ecto.UUID.t(), String.t() | nil) :: String.t() | nil
  def avatar_key(_id, _url) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.avatar_key/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Broadcast a `friend_updated` event to all accepted friends.
    
    Used when public user data changes: map presence, display name, avatar,
    player metadata, ship metadata, lobby/party state, etc.
    
  """
  @spec broadcast_friend_update(Gamend.Accounts.User.t()) :: :ok
  def broadcast_friend_update(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.broadcast_friend_update/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Broadcast a `member_updated` event to the user's current lobby and
    party channels so other members see the profile change (display name, avatar,
    metadata, etc.) in real-time.
    
    This is fire-and-forget and safe to call even when the user is not in a lobby
    or party.
    
  """
  @spec broadcast_member_update(Gamend.Accounts.User.t()) :: :ok
  def broadcast_member_update(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.broadcast_member_update/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Broadcast that the given user has been updated.
    
    This helper is intentionally small and only broadcasts a compact payload
    intended for client consumption through the `user:<id>` topic.
    
  """
  @spec broadcast_user_update(Gamend.Accounts.User.t()) :: :ok
  def broadcast_user_update(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.broadcast_user_update/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Stores `user` under the canonical user cache key (with the standard TTL).
    
    Call after writes that update the user row outside this module (e.g. lobby
    or party membership) so subsequent `get_user/1` reads stay warm and
    consistent instead of serving the pre-write struct until the TTL expires.
    
  """
  @spec cache_user(Gamend.Accounts.User.t()) :: Gamend.Accounts.User.t()
  def cache_user(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.cache_user/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `user` may upload an avatar, per `anonymous_can_upload_avatar`.
    
  """
  @spec can_upload_avatar?(Gamend.Accounts.User.t()) :: boolean()
  def can_upload_avatar?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.can_upload_avatar?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Keep an account that was scheduled for deletion. A no-op for one that was not.
    
  """
  @spec cancel_deletion(Gamend.Accounts.User.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t()}
  def cancel_deletion(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.cancel_deletion/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user display_name.
    
  """
  @spec change_user_display_name(Gamend.Accounts.User.t()) :: Ecto.Changeset.t()
  def change_user_display_name(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_display_name/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user display_name.
    
  """
  @spec change_user_display_name(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
  def change_user_display_name(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_display_name/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user email.
    
    See `Gamend.Accounts.User.email_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_email(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_email(Gamend.Accounts.User.t()) :: Ecto.Changeset.t()
  def change_user_email(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_email/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user email.
    
    See `Gamend.Accounts.User.email_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_email(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_email(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
  def change_user_email(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_email/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user email.
    
    See `Gamend.Accounts.User.email_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_email(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_email(Gamend.Accounts.User.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_user_email(_user, _attrs, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_email/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user password.
    
    See `Gamend.Accounts.User.password_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_password(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_password(Gamend.Accounts.User.t()) :: Ecto.Changeset.t()
  def change_user_password(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_password/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user password.
    
    See `Gamend.Accounts.User.password_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_password(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_password(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
  def change_user_password(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_password/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns an `%Ecto.Changeset{}` for changing the user password.
    
    See `Gamend.Accounts.User.password_changeset/3` for a list of supported options.
    
    ## Examples
    
        iex> change_user_password(user)
        %Ecto.Changeset{data: %User{}}
    
    
  """
  @spec change_user_password(Gamend.Accounts.User.t(), map(), keyword()) :: Ecto.Changeset.t()
  def change_user_password(_user, _attrs, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_password/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec change_user_registration(Gamend.Accounts.User.t()) :: Ecto.Changeset.t()
  def change_user_registration(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_registration/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec change_user_registration(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
  def change_user_registration(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_registration/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A registration changeset for live form feedback, with the uniqueness query
    skipped.
    
    `change_user_registration/2` runs `unsafe_validate_unique`, which is right on
    submit and wrong on every keystroke: the registration form's `validate` event
    is neither rate-limited nor captcha'd, so running it there turned the form
    into an unauthenticated oracle for "does this address have an account here?",
    one query per character typed. Submitting still checks, and the unique index
    is what actually enforces it.
    
    Separate function rather than an option, because `mix gen.sdk` cannot generate
    a stub for a function carrying two default arguments.
    
  """
  @spec change_user_registration_for_validation(Gamend.Accounts.User.t(), map()) ::
          Ecto.Changeset.t()
  def change_user_registration_for_validation(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_user_registration_for_validation/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec change_username(Gamend.Accounts.User.t()) :: Ecto.Changeset.t()
  def change_username(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_username/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec change_username(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
  def change_username(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.change_username/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    `approve/2` without spending the code, for a page that posts it on.
  """
  @spec check_account_change(Gamend.Accounts.User.t(), String.t() | nil) ::
          :ok
          | {:error,
             :recent_sign_in_required
             | :email_code_required
             | :wrong_code
             | {:locked, pos_integer()}}
  def check_account_change(_user, _code) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: 0

      _ ->
        raise "Gamend.Accounts.check_account_change/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Confirms a user's email by setting confirmed_at timestamp.
    
    ## Examples
    
        iex> confirm_user(user)
        {:ok, %User{}}
    
    
  """
  @spec confirm_user(Gamend.Accounts.User.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t()}
  def confirm_user(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.confirm_user/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Confirms the unconfirmed account registered to `email` with the code from
    its confirmation email, sets its password, and returns it signed in by the
    caller (`POST /api/v1/register/confirm`).
    
    The code is the proof that the caller reads the inbox, which is why the
    password is set here and never at registration.
    
    - `{:error, %Ecto.Changeset{}}` for a password the account would refuse.
      It is checked before the code, so it costs no attempt and says nothing
      about the code.
    - `{:error, :invalid_code}` for a wrong, spent or expired code, or an
      address with no account waiting: the same answer, so it tells no one
      which addresses are registered.
    - `{:error, :already_confirmed}` for the right code of an account that
      has a password already (its link was opened, then a password chosen in
      settings): it has nothing to set, and whoever holds the code reads the
      inbox, so may learn to log in instead. The code is spent.
    
    The right code of an account the link confirmed, which has no password
    yet, sets one and signs in as for one never confirmed: the player who
    opened the link on a computer finishes in the game that waited on the
    code.
    - `{:error, {:locked, seconds}}`: a wrong code counts toward the address's
      sign-in lockout (`Gamend.Accounts.LoginLockouts`), shared with passwords.
      The failure that locks it also voids the code, so guessing needs a fresh
      email for every few tries; the link keeps working.
    
    Success revokes every earlier token of the account, as a password change
    does, and returns them so the caller can disconnect the sessions.
    
  """
  @spec confirm_user_by_code(String.t(), String.t(), String.t()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error,
             :invalid_code | :already_confirmed | {:locked, pos_integer()} | Ecto.Changeset.t()}
  def confirm_user_by_code(_email, _code, _password) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.confirm_user_by_code/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Confirm a user by the token in the emailed link (context: "confirm").
    
    Returns {:ok, user} when the token is valid and user was confirmed.
    Returns {:error, :not_found} or {:error, :invalid} when token is invalid/expired.
    
    Confirming spends the link, not the code sent with it. An account
    confirmed this way has no password: registration takes none, and one set
    before the address was proved is removed, since whoever set it may not own
    the inbox (an account registered when the API still took one, or a guest
    account that was given an email). Its owner sets one in settings, where
    the link's page signs them in, or with the code, which still works: a
    game client that registered waits on the code, and its player may open
    the link on a computer instead (`confirm_user_by_code/3`).
    
  """
  @spec confirm_user_by_token(String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :invalid | :not_found}
  def confirm_user_by_token(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.confirm_user_by_token/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    How many accounts hold the admin flag.
    
    Used to refuse the write that would take that number to zero: nothing else can
    grant `is_admin`, so an installation that reaches zero admins cannot be
    administered again.
    
  """
  @spec count_admins() :: non_neg_integer()
  def count_admins() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_admins/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Row count for `list_all_users/2` under the same filters.
  """
  @spec count_list_all_users(map()) :: non_neg_integer()
  def count_list_all_users(_filters \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_list_all_users/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users matching a username/display name query or exact id. Returns integer.
    
  """
  @spec count_search_users(String.t()) :: non_neg_integer()
  def count_search_users(_query) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_search_users/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users who are not yet activated (is_activated == false).
    
  """
  @spec count_unactivated_users() :: non_neg_integer()
  def count_unactivated_users() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_unactivated_users/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts tokens for a given user.
    
  """
  @spec count_user_tokens(Ecto.UUID.t()) :: non_neg_integer()
  def count_user_tokens(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_user_tokens/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns the total number of users.
    
  """
  @spec count_users() :: non_neg_integer()
  def count_users() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users currently seated in a lobby (`users.lobby_id`, indexed).
  """
  @spec count_users_in_lobbies() :: non_neg_integer()
  def count_users_in_lobbies() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users_in_lobbies/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users currently in a party (`users.party_id`, indexed).
  """
  @spec count_users_in_parties() :: non_neg_integer()
  def count_users_in_parties() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users_in_parties/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users currently marked as online.
    
  """
  @spec count_users_online() :: non_neg_integer()
  def count_users_online() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users_online/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users with a password set (hashed_password not nil/empty).
    
  """
  @spec count_users_with_password() :: non_neg_integer()
  def count_users_with_password() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users_with_password/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Count users with non-empty provider id for a given provider field (e.g. :google_id)
    
  """
  @spec count_users_with_provider(atom()) :: non_neg_integer()
  def count_users_with_provider(_provider_field) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.count_users_with_provider/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Deletes a user and associated resources.
    
    `by` says who or what asked (a `Gamend.Accounts.DeletedBy`), counted as the
    `by` of the `accounts.deleted` event once the row is gone. It has no user
    id, so it is a count and never a row: nothing kept names the account.
    
    Returns `{:ok, user}` on success, `{:error, :not_found}` when the user was
    deleted first, or `{:error, changeset}` on failure.
    
  """
  @spec delete_user(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def delete_user(_user, _by \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.delete_user/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Removes every stored object belonging to `user_id`.
    
    Best-effort, like `prune_user_avatars/2`: a storage backend that is down must
    not block an account deletion that has already happened at the database level.
    
  """
  @spec delete_user_storage(Ecto.UUID.t()) :: :ok
  def delete_user_storage(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.delete_user_storage/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Days a player's own deletion waits (`auth.deletion_grace_days`); 0 deletes at once.
  """
  @spec deletion_grace_days() :: non_neg_integer()
  def deletion_grace_days() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.deletion_grace_days/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `user` is waiting out a deletion grace period.
  """
  @spec deletion_scheduled?(Gamend.Accounts.User.t() | nil) :: boolean()
  def deletion_scheduled?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.deletion_scheduled?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delivers the magic link login instructions to the given user.
    
  """
  @spec deliver_login_instructions(Gamend.Accounts.User.t(), (String.t() -> String.t())) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_login_instructions(_user, _magic_link_url_fun) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.deliver_login_instructions/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec deliver_user_confirmation_instructions(Gamend.Accounts.User.t(), (String.t() ->
                                                                            String.t())) ::
          {:ok, Swoosh.Email.t()} | {:error, :already_confirmed | term()}
  def deliver_user_confirmation_instructions(_user, _confirmation_url_fun) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.deliver_user_confirmation_instructions/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delivers the update email instructions to the given user.
    
    ## Examples
    
        iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm_email/#{&1}"))
        {:ok, %{to: ..., body: ...}}
    
    
  """
  @spec deliver_user_update_email_instructions(
          Gamend.Accounts.User.t(),
          String.t() | nil,
          (String.t() -> String.t()),
          keyword()
        ) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_user_update_email_instructions(
        _user,
        _current_email,
        _update_email_url_fun,
        _opts \\ []
      ) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.deliver_user_update_email_instructions/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether device-based auth is enabled. Defaults to on.
  """
  @spec device_auth_enabled?() :: boolean()
  def device_auth_enabled?() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.device_auth_enabled?/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    How to name a user in text a PLAYER reads: `"Ana (drift-2378)"`, or just the
    username when there is no display name. Mirrors the client's
    `UserDisplayUtil.name_with_username`, so a notification and the friends list
    it sends you to name the same person the same way.
    
    Never falls back to the id. Every account has a server-assigned username, and
    `"User #0198f7be-…"` reads like a name while telling the reader nothing.
    
  """
  @spec display_label(Gamend.Accounts.User.t() | Ecto.UUID.t() | nil) :: String.t()
  def display_label(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Accounts.display_label/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The short form of `display_label/1`: the display name, or the username when
    there is none. No parenthesised handle.
    
    Use this where the name sits inside a sentence the player reads — "Ana
    invited you" — and `display_label/1` where it stands on its own and the
    handle disambiguates, such as an admin table or a friends list.
    
    This exists because the fallback was being written inline, differently, in
    four places: parties sent `display_name || ""`, so an invite from a player
    who had set no display name arrived from nobody; group invites wrote
    `display_name || username`; three admin views fell through to the email and
    then the raw id, which `display_label/1` documents as the thing not to do.
    
  """
  @spec display_name(Gamend.Accounts.User.t() | Ecto.UUID.t() | nil) :: String.t()
  def display_name(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Accounts.display_name/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    `changeset` without the refusal `email_taken?/1` finds, valid when it was the only one.
  """
  @spec drop_email_taken(Ecto.Changeset.t()) :: Ecto.Changeset.t()
  def drop_email_taken(_changeset) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.drop_email_taken/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Accounts whose deletion date has passed. For `Gamend.Retention`.
  """
  @spec due_deletions_query() :: Ecto.Query.t()
  def due_deletions_query() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.due_deletions_query/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether a change to how `user` signs in takes an emailed code.
  """
  @spec email_code_required?(Gamend.Accounts.User.t()) :: boolean()
  def email_code_required?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.email_code_required?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `changeset` refuses its email because another account has it.
    
    The person who typed the address may not learn that: it would say which
    addresses have accounts. The caller answers as for a free address, and the
    owner hears by email (`notify_existing_account/4`).
    
  """
  @spec email_taken?(Ecto.Changeset.t()) :: boolean()
  def email_taken?(_changeset) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.email_taken?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Ends the sign-in a session token belongs to: every session of it, and with
    them the API tokens handed to that browser's game (`signed_in?/2`). Answers
    the sessions it deleted, whose sockets are the caller's to disconnect.
    
  """
  @spec end_sign_in(binary()) :: [%{token: binary()}]
  def end_sign_in(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.end_sign_in/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by Apple ID or creates a new user from OAuth data.
    
    ## Examples
    
        iex> find_or_create_from_apple(%{apple_id: "123", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_apple(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_apple(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_apple/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds or creates a user associated with the given device_id.
    
    If a user already exists with the device_id we return it. Otherwise we
    create an anonymous confirmed user and attach the device_id.
    
  """
  @spec find_or_create_from_device(String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :disabled | Ecto.Changeset.t() | term()}
  def find_or_create_from_device(_device_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_device/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds or creates a user associated with the given device_id.
    
    If a user already exists with the device_id we return it. Otherwise we
    create an anonymous confirmed user and attach the device_id.
    
  """
  @spec find_or_create_from_device(String.t(), map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :disabled | Ecto.Changeset.t() | term()}
  def find_or_create_from_device(_device_id, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_device/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by Discord ID or creates a new user from OAuth data.
    
    ## Examples
    
        iex> find_or_create_from_discord(%{discord_id: "123", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_discord(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_discord(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_discord/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by Facebook ID or creates a new user from OAuth data.
    
    ## Examples
    
        iex> find_or_create_from_facebook(%{facebook_id: "123", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_facebook(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_facebook(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_facebook/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by GitHub ID or creates a new user from OAuth data.
    
    ## Examples
    
        iex> find_or_create_from_github(%{github_id: "123", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_github(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_github(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_github/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by Google ID or creates a new user from OAuth data.
    
    ## Examples
    
        iex> find_or_create_from_google(%{google_id: "123", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_google(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_google(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_google/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Finds a user by Steam ID or creates a new user from Steam OpenID data.
    
    ## Examples
    
        iex> find_or_create_from_steam(%{steam_id: "12345", email: "user@example.com"})
        {:ok, %User{}}
    
    
  """
  @spec find_or_create_from_steam(map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def find_or_create_from_steam(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.find_or_create_from_steam/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Generates a session token.
    
    `replaces` is the session token the browser holds now, if any. When it is
    this user's, the new one continues the same sign-in, so `end_sign_in/1` ends
    both.
    
  """
  @spec generate_user_session_token(Gamend.Accounts.User.t(), binary() | nil) :: binary()
  def generate_user_session_token(_user, _replaces \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.generate_user_session_token/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns a map of linked OAuth providers for the user.
    
    Each provider is a boolean indicating whether that provider is linked.
    
  """
  @spec get_linked_providers(Gamend.Accounts.User.t()) :: %{
          google: boolean(),
          facebook: boolean(),
          github: boolean(),
          discord: boolean(),
          apple: boolean(),
          steam: boolean(),
          device: boolean()
        }
  def get_linked_providers(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Accounts.get_linked_providers/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets a single user by ID.
    
    Returns `nil` if the User does not exist.
    
    ## Examples
    
        iex> get_user(123)
        %User{}
    
        iex> get_user(Ecto.UUID.generate())
        nil
    
    
  """
  @spec get_user(Ecto.UUID.t()) :: Gamend.Accounts.User.t() | nil
  def get_user(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets a single user.
    
    Raises `Ecto.NoResultsError` if the User does not exist.
    
    ## Examples
    
        iex> get_user!(123)
        %User{}
    
        iex> get_user!(456)
        ** (Ecto.NoResultsError)
    
    
  """
  @spec get_user!(Ecto.UUID.t()) :: Gamend.Accounts.User.t()
  def get_user!(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.get_user!/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their Apple ID.
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_apple_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_apple_id(_apple_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_apple_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The account an emailed confirmation link belongs to, or `nil` for a link
    that is malformed, spent or expired. It only reads: the page the link opens
    shows the account, and confirming waits for its button
    (`confirm_user_by_token/1`), so a mail scanner that opens every link in an
    email confirms nothing and spends nothing.
    
  """
  @spec get_user_by_confirm_token(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_confirm_token(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_confirm_token/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their Discord ID.
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_discord_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_discord_id(_discord_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_discord_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets a user by email.
    
    ## Examples
    
        iex> get_user_by_email("foo@example.com")
        %User{}
    
        iex> get_user_by_email("unknown@example.com")
        nil
    
    
  """
  @spec get_user_by_email(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_email(_email) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_email/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets a user by email and password. `nil` for a wrong password, for an
    address locked by too many failures, and for an email not yet confirmed
    (`authenticate_by_password/2` says which).
    
    ## Examples
    
        iex> get_user_by_email_and_password("foo@example.com", "correct_password")
        %User{}
    
        iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
        nil
    
    
  """
  @spec get_user_by_email_and_password(String.t(), String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_email_and_password(_email, _password) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_email_and_password/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their Facebook ID.
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_facebook_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_facebook_id(_facebook_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_facebook_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their GitHub ID.
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_github_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_github_id(_github_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_github_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their Google ID.
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_google_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_google_id(_google_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_google_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets the user with the given magic link token.
    
  """
  @spec get_user_by_magic_link_token(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_magic_link_token(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_magic_link_token/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets the user with the given signed token.
    
    If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
    
  """
  @spec get_user_by_session_token(binary()) :: {Gamend.Accounts.User.t(), DateTime.t()} | nil
  def get_user_by_session_token(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_session_token/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Get a user by their Steam ID (steam_id).
    
    Returns `%User{}` or `nil`.
    
  """
  @spec get_user_by_steam_id(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_steam_id(_steam_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_steam_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Gets a user by their unique username handle (case-insensitive; usernames
    are stored lowercase).
    
  """
  @spec get_user_by_username(String.t()) :: Gamend.Accounts.User.t() | nil
  def get_user_by_username(_username) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Accounts.User{
            id: 0,
            email: "",
            display_name: nil,
            metadata: %{},
            is_admin: false,
            lobby_id: Enum.random([nil, ""]),
            party_id: Enum.random([nil, ""]),
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Accounts.get_user_by_username/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns whether the user has a password set.
    
  """
  @spec has_password?(Gamend.Accounts.User.t()) :: boolean()
  def has_password?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.has_password?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Public cache invalidation for cross-module use (lobbies, parties, groups).
    Accepts a user ID and clears both the primary and all index caches.
    
  """
  @spec invalidate_user_cache_by_id(Ecto.UUID.t()) :: :ok
  def invalidate_user_cache_by_id(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.invalidate_user_cache_by_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Link an OAuth provider to an existing user account. Updates the user
    via the provider's oauth changeset while being careful not to overwrite
    existing email or avatars.
    
    `{:error, :email_not_confirmed}` for an account whose address nobody has
    proved, unless the provider vouches for that very address: the link would
    outlive the owner claiming the account by its inbox.
    
    Example: link_account(user, %{discord_id: "123", profile_url: "https://..."}, :discord_id, &User.discord_oauth_changeset/2)
    
  """
  @spec link_account(Gamend.Accounts.User.t(), map(), atom(), (Gamend.Accounts.User.t(), map() ->
                                                                 Ecto.Changeset.t())) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error,
             :email_not_confirmed | Ecto.Changeset.t() | {:conflict, Gamend.Accounts.User.t()}}
  def link_account(_user, _attrs, _provider_id_field, _changeset_fn) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.link_account/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Link a device_id to an existing user account. This allows the user to
    authenticate using the device_id in addition to their OAuth providers.
    
    Returns {:ok, user} on success or {:error, changeset} if the device_id
    is already used by another account. `{:error, :email_not_confirmed}` for an
    account whose address nobody has proved, as `link_account/4`.
    
  """
  @spec link_device_id(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :email_not_confirmed | Ecto.Changeset.t()}
  def link_device_id(_user, _device_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.link_device_id/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Ids of every admin user.
    
    Used to fan a moderation alert out to whoever can act on it. Not cached: the
    callers are rare (a chat report arriving), and a stale list would silently
    skip a newly promoted moderator.
    
  """
  @spec list_admin_ids() :: [Ecto.UUID.t()]
  def list_admin_ids() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.list_admin_ids/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Admin user listing: search across identity fields (or an exact id), optional
    facet filters, sorting and pagination — the query behind the admin Users page.
    
    Distinct from `search_users/2`, the privacy-safe player search: this matches
    sensitive fields a player cannot, so it is admin-only.
    
    `filters` keys (string or atom): `:search` (term or full id), `:facets` (list
    of `"online"`, `"unactivated"`, `"banned"` (an active account ban), `"unverified"` — an email never confirmed —
    and provider names). `opts`: `:page`,
    `:page_size`, `:sort_field`, `:sort_dir`.
    
  """
  @spec list_all_users(
          map(),
          keyword()
        ) :: [Gamend.Accounts.User.t()]
  def list_all_users(_filters \\ %{}, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.list_all_users/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Lists tokens for a given user, optionally filtered by context.
    
  """
  @spec list_user_tokens(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Accounts.UserToken.t()]
  def list_user_tokens(_user_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.list_user_tokens/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The code `request_login_code/4` sent: signed in, as the magic link signs in
    (`Gamend.Accounts.login_user_by_magic_link/1`). A confirmed account keeps
    its password and sessions; one not yet confirmed is confirmed, its password
    dropped and every earlier token revoked, for the reasons that function
    gives. The answers are `reset_password_by_code/3`'s but the changeset: a
    wrong code counts toward the address's sign-in lockout.
    
    Every code the server emails proves the same thing, that the caller reads
    the inbox, so the code of a confirmation or a reset signs in too.
    
  """
  @spec login_user_by_code(String.t(), String.t()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, :invalid_code | {:locked, pos_integer()} | Ecto.Changeset.t()}
  def login_user_by_code(_email, _code) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.login_user_by_code/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Logs the user in by magic link.
    
    There are three cases to consider:
    
    1. The user has already confirmed their email. They are logged in
       and the magic link is expired.
    
    2. The user has not confirmed their email. Opening the link proves they
       own the inbox, so the user gets confirmed, logged in, and all tokens -
       including session ones - are expired.
    
    3. As 2, with a password set: registered when `POST /api/v1/register` still
       took one, or a guest account given an email, and never confirmed. The
       password is removed as the email is confirmed. Whoever set it did so
       before anyone proved they own the inbox, so it may be someone else's,
       and kept it would sign them into the account its owner has just claimed
       (the "Mixing magic link and password registration" section of
       `mix help phx.gen.auth`). The owner sets a new one in settings. The
       confirmation email's link removes it the same way
       (`Gamend.Accounts.confirm_user_by_token/1`); its code sets the password.
    
  """
  @spec login_user_by_magic_link(String.t()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, :not_found | Ecto.Changeset.t() | term()}
  def login_user_by_magic_link(_token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.login_user_by_magic_link/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Merges `patch` into the user's metadata, leaving untouched every key it does
    not mention.
    
    The counterpart to `Gamend.Lobbies.merge_metadata/2`, and for the same
    reason: `metadata` is one shared map, so a writer that replaces it wipes keys
    belonging to code it has never heard of. Top-level merge, serialized so two
    concurrent merges cannot lose each other.
    
  """
  @spec merge_metadata(Gamend.Accounts.User.t(), map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def merge_metadata(_user, _patch) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.merge_metadata/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Someone tried to sign up with `email`, which already has an account: the
    confirmation again if it never confirmed, else a login link. In the
    background, so the sign-up answers as soon as it does for a free address.
    
  """
  @spec notify_existing_account(
          String.t(),
          (String.t() -> String.t()),
          (String.t() -> String.t()),
          module()
        ) :: :ok
  def notify_existing_account(_email, _confirmation_url_fun, _login_url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.notify_existing_account/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    One of the icons people pick (`Gamend.Icons.picks/0`) as the user's avatar,
    in one of its colours (nil or `""` for none), as the settings page's Save
    sets it: its URL (`Gamend.Icons.path/2`) in `profile_url`, the uploaded
    pictures it replaces gone from storage. The icon stored already is kept as
    it is, nothing written; an icon the user only shows (their id's, while
    `profile_url` holds a provider's picture) is written, so the provider's
    picture never comes back over it. Refused: `:unknown_icon` for a name not
    in the picks, `:unknown_color` for a colour not in `Gamend.Icons.colors/0`,
    and whatever the `before_user_update` hook refuses (`update_user_avatar/2`).
    
  """
  @spec pick_avatar_icon(Gamend.Accounts.User.t(), String.t(), String.t() | nil) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error,
             :unknown_icon | :unknown_color | Ecto.Changeset.t() | {:hook_rejected, term()}}
  def pick_avatar_icon(_user, _name, _color) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.pick_avatar_icon/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    One of the host's pictures as the user's avatar, or its default icon
    (`Gamend.Avatars.pickable?/1`), as the host's picker page sets it once it
    has checked the picture is theirs to wear: stored in `profile_url` like
    an icon, the uploaded pictures it replaces gone from storage. Refused:
    `:unknown_picture` for any other URL, and whatever the `before_user_update`
    hook refuses (`update_user_avatar/2`).
    
  """
  @spec pick_avatar_picture(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, :unknown_picture | Ecto.Changeset.t() | {:hook_rejected, term()}}
  def pick_avatar_picture(_user, _url) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.pick_avatar_picture/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Aggregate player counts for the public stats endpoint.
    
    Every field is derived, never a counter: a counter would put a write on the
    login path (SQLite has one writer) and would drift from the bulk updates in
    `touch_users/1` and `StalePresenceSweeper`. `players_online` rides the
    partial index over online rows, so it scans the smallest set; the unfiltered
    `players_total` cannot use an index at all, which is what the cache is for.
    
  """
  @spec player_stats() :: %{
          players_online: non_neg_integer(),
          players_total: non_neg_integer(),
          players_offline: non_neg_integer(),
          players_in_lobbies: non_neg_integer(),
          players_in_parties: non_neg_integer()
        }
  def player_stats() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Accounts.player_stats/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Delete a user's stored avatar objects except `keep_key`.
    
    Each new avatar gets a fresh random key (`avatars/<user_id>/<rand><ext>`), so
    without this the previous upload or mirror copy lingers in storage forever.
    Best-effort: a failed cleanup leaves the old object rather than failing the
    update that already succeeded.
    
  """
  @spec prune_user_avatars(Ecto.UUID.t(), String.t()) :: :ok
  def prune_user_avatars(_user_id, _keep_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.prune_user_avatars/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Re-derive `account_class` for a user whose stored answer has not changed.
    
    An account graduates on the first of its birth month, and nothing writes to it
    on that day — the derivation is a function of the calendar, not of an event.
    Call this to bring the denormalised column back in step, from a scheduled
    sweep or on login.
    
  """
  @spec refresh_account_class(Gamend.Accounts.User.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def refresh_account_class(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.refresh_account_class/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    `register_user_and_deliver/3` for a game client (`POST /api/v1/register`):
    every account it makes starts unconfirmed and is sent the email, the first
    one too. A client has no page to sign the first account in, and with no
    password it could not sign in any other way, so it confirms with the code
    like everyone else (`confirm_user_by_code/3`). It still becomes the admin.
    
  """
  @spec register_unconfirmed_user_and_deliver(
          Gamend.Types.user_registration_attrs(),
          (String.t() -> String.t()),
          module()
        ) :: {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def register_unconfirmed_user_and_deliver(_attrs, _confirmation_url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.register_unconfirmed_user_and_deliver/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Registers a user.
    
    ## Attributes
    
    See `t:Gamend.Types.user_registration_attrs/0` for available fields.
    
    ## Examples
    
        iex> register_user(%{email: "user@example.com", password: "secret123"})
        {:ok, %User{}}
    
        iex> register_user(%{email: "invalid"})
        {:error, %Ecto.Changeset{}}
    
    
  """
  @spec register_user(Gamend.Types.user_registration_attrs()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t()}
  def register_user(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.register_user/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Register a user and queue its confirmation email.
    
    `confirmation_url_fun` maps an encoded token to the confirmation URL. The
    email goes out from the `mailers` queue (`Gamend.Accounts.ConfirmationMailer`),
    enqueued in the transaction that inserts the user: the call returns once
    both are committed, without waiting on SMTP, and a failed send is retried
    there. The email carries a link and a code (`confirm_user_by_code/3`).
    
    The first user becomes the admin and is confirmed, with no email: the
    browser form signs it in itself. A caller that cannot uses
    `register_unconfirmed_user_and_deliver/3`.
    
    No password is taken. Whoever registers an address has not shown they own
    it, so a password chosen now could be someone else's, and it would sign them
    into the account once the address's owner confirmed it. The password is set
    after the inbox is proved: with the code, or in the settings the link opens.
    
  """
  @spec register_user_and_deliver(Gamend.Types.user_registration_attrs(), (String.t() ->
                                                                             String.t())) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def register_user_and_deliver(_attrs, _confirmation_url_fun) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.register_user_and_deliver/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Register a user and queue its confirmation email.
    
    `confirmation_url_fun` maps an encoded token to the confirmation URL. The
    email goes out from the `mailers` queue (`Gamend.Accounts.ConfirmationMailer`),
    enqueued in the transaction that inserts the user: the call returns once
    both are committed, without waiting on SMTP, and a failed send is retried
    there. The email carries a link and a code (`confirm_user_by_code/3`).
    
    The first user becomes the admin and is confirmed, with no email: the
    browser form signs it in itself. A caller that cannot uses
    `register_unconfirmed_user_and_deliver/3`.
    
    No password is taken. Whoever registers an address has not shown they own
    it, so a password chosen now could be someone else's, and it would sign them
    into the account once the address's owner confirmed it. The password is set
    after the inbox is proved: with the code, or in the settings the link opens.
    
  """
  @spec register_user_and_deliver(
          Gamend.Types.user_registration_attrs(),
          (String.t() -> String.t()),
          module()
        ) :: {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def register_user_and_deliver(_attrs, _confirmation_url_fun, _notifier) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.register_user_and_deliver/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A player deleting their own account, with the `reason` they picked (a
    `Gamend.Accounts.DeletionReason`, or nil when they picked none).
    
    Counted as `accounts.deletion_requested` (its `reason` dimension) whatever
    happens next: a request the player later cancels by signing in still
    counts, since the reason is what they said when they asked.
    
    With `auth.deletion_grace_days` at 0 the account is deleted now, by
    `delete_user/2`. Otherwise it is scheduled that many days out and signed out
    everywhere (every session, access, refresh and personal API token), and
    `Gamend.Retention` deletes it on the day unless its owner signs in on the
    website first (`cancel_deletion/1`). An account already scheduled keeps its
    date. The expired session tokens come back so the caller can disconnect
    their LiveViews. `{:error, :not_found}` when another delete took the
    account first.
    
    Admin deletions and the retention sweeps call `delete_user/2` and never wait.
    
  """
  @spec request_deletion(Gamend.Accounts.User.t(), String.t() | nil) ::
          {:ok, :deleted}
          | {:ok, {:scheduled, Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, :not_found | Ecto.Changeset.t()}
  def request_deletion(_user, _reason \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.request_deletion/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Emails `user` a code, replacing the one before it.
    
    - `:ok` also within a minute of the last one, when nothing more is sent and
      that one still works, so a stolen session cannot fill the inbox.
    - `{:error, :email_not_confirmed}` for an account with no confirmed address.
    - `{:error, {:locked, seconds}}` while the address is locked by failures.
    
  """
  @spec request_email_code(Gamend.Accounts.User.t(), module()) ::
          :ok | {:error, :email_not_confirmed | {:locked, pos_integer()}}
  def request_email_code(_user, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: 0

      _ ->
        raise "Gamend.Accounts.request_email_code/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The account at `email` is emailed six digits that `login_user_by_code/2`
    signs in with, typed on the site's log-in page or in a game
    (`POST /api/v1/login/code`). Answers as `request_password_reset/3` does:
    always `:ok`, at most one email per account per minute, only the newest
    code works.
    
    With `link: true` (the site) the email carries a magic link too, `url_fun`'s
    (`Gamend.Accounts.login_user_by_magic_link/1`): one press where the email is
    read, and the way in for an address whose codes and passwords are locked by
    someone else's guesses.
    
  """
  @spec request_login_code(String.t(), (String.t() -> String.t()), module(), keyword()) :: :ok
  def request_login_code(_email, _url_fun, _notifier \\ nil, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.request_login_code/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A password forgotten, for a game client (`POST /api/v1/password/reset`):
    the account at `email` is emailed six digits (`ConfirmationMailer` with
    `reset: true`) that `reset_password_by_code/3` takes with a new password.
    Always `:ok`, whether or not the address has an account, so it tells no
    one which addresses are registered; at most one email per account per
    minute goes out. Only the newest code works, as a confirmation's.
    
  """
  @spec request_password_reset(String.t(), (String.t() -> String.t()), module()) :: :ok
  def request_password_reset(_email, _url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.request_password_reset/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    An email change a game client asks for (`POST /api/v1/me/email`), as the
    settings page's Save asks for one: the new address is emailed the page's
    link and six digits `update_user_email_by_code/2` takes, and nothing
    changes until one of them comes back. A guest adds its first address the
    same way.
    
    - `:ok` when the email went, and when the address belongs to another
      account, which gets nothing: refusing would tell any account which
      addresses have one, as the page's answer does not.
    - `:ok` and no email within a minute of the last one asked for, so a
      client cannot turn the call into a way to mail any address over and
      over; the code already sent still works.
    - `{:error, changeset}` for an address the account would refuse, or the
      one it has.
    
  """
  @spec request_user_email_change(
          Gamend.Accounts.User.t(),
          map(),
          (String.t() -> String.t()),
          module()
        ) ::
          :ok | {:error, Ecto.Changeset.t()}
  def request_user_email_change(_user, _attrs, _update_email_url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Accounts.request_user_email_change/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether new accounts require manual admin activation before they can log in.
    
  """
  @spec require_account_activation?() :: boolean()
  def require_account_activation?() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.require_account_activation?/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Sends the confirmation email again, with a new code, to the unconfirmed
    account registered to `email` (`POST /api/v1/register/resend`). Only the
    newest code works; links already sent keep working until they expire.
    
    Always `:ok`, whether or not such an account exists, so it tells no one
    which addresses are registered. At most one email per account per minute
    is queued; the rest are dropped.
    
  """
  @spec resend_confirmation(String.t(), (String.t() -> String.t()), module()) :: :ok
  def resend_confirmation(_email, _confirmation_url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.resend_confirmation/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The code `request_password_reset/3` sent, and the account's new password:
    set, the account confirmed if it was not, and every earlier token of it
    revoked, as `confirm_user_by_code/3` does and with its answers but
    `:already_confirmed`, which a reset never is.
    
  """
  @spec reset_password_by_code(String.t(), String.t(), String.t()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, :invalid_code | {:locked, pos_integer()} | Ecto.Changeset.t()}
  def reset_password_by_code(_email, _code, _password) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.reset_password_by_code/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Revokes every credential the user holds: all session tokens are deleted and
    `token_version` is bumped, which invalidates all previously issued JWT
    access and refresh tokens ("log out everywhere").
    
    Returns `{:ok, {user, expired_tokens}}`.
    
  """
  @spec revoke_all_tokens(Gamend.Accounts.User.t()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, Ecto.Changeset.t()}
  def revoke_all_tokens(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.revoke_all_tokens/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Revokes all session tokens for a user (mass logout).
    
  """
  @spec revoke_all_user_sessions(Ecto.UUID.t()) :: {non_neg_integer(), nil}
  def revoke_all_user_sessions(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.revoke_all_user_sessions/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Search users by the start of their username or display name (any case), or
    by exact id.
    
    Best match first: the player with exactly that id, then that username, then
    that display name, then the other matches by username. A page is therefore
    stable, and the player someone typed in full is never past the first one,
    however many names start the same way.
    
    ## Options
    
    See `t:Gamend.Types.pagination_opts/0` for available options.
    
  """
  @spec search_users(String.t()) :: [Gamend.Accounts.User.t()]
  def search_users(_query) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.search_users/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Search users by the start of their username or display name (any case), or
    by exact id.
    
    Best match first: the player with exactly that id, then that username, then
    that display name, then the other matches by username. A page is therefore
    stable, and the player someone typed in full is never past the first one,
    however many names start the same way.
    
    ## Options
    
    See `t:Gamend.Types.pagination_opts/0` for available options.
    
  """
  @spec search_users(String.t(), Gamend.Types.pagination_opts()) :: [Gamend.Accounts.User.t()]
  def search_users(_query, _opts) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Accounts.search_users/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Serialize a user into the compact payload used by realtime updates.
    
  """
  @spec serialize_user_payload(Gamend.Accounts.User.t()) :: map()
  def serialize_user_payload(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Accounts.serialize_user_payload/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The stored object `key` (`avatars/<user_id>/…`) as the user's avatar, as an
    upload or a copy of a provider's picture sets it.
    
    The pictures it replaces are deleted from storage. When it is refused, by
    the `before_user_update` hook or the changeset, the object itself is deleted
    instead, unless it is the avatar already.
    
  """
  @spec set_uploaded_avatar(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def set_uploaded_avatar(_user, _key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.set_uploaded_avatar/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Record a user's age answer and re-derive what it permits.
    
    Three things happen together, and they have to: the answer is stored, the
    denormalised `account_class` is recomputed from it, and `grandfathered_at` is
    cleared. That last one is the point — an account that predated the age gate
    stops being treated as an adult-by-default the moment it tells us what it
    actually is, in whichever direction that goes.
    
    Refuses with `{:error, :age_change_not_allowed}` when the answer would raise
    the user's age without a stronger signal than the one already recorded. See
    `AgePolicy.may_change_age?/4`: lowering is always allowed, because it only
    ever increases protection.
    
    `attrs` must carry `birth_year`, `birth_month` and `age_method`, and should
    carry `age_country` — without it the highest digital-consent age in the table
    applies, which is the safe reading but not always the right one.
    
  """
  @spec set_user_age(Gamend.Accounts.User.t(), map()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def set_user_age(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.set_user_age/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Mark a user as offline and update last_seen_at.
    
    Writes only on a real online→offline transition (see `set_user_online/1`).
    
    Returns {:ok, user} on success.
    
  """
  @spec set_user_offline(Ecto.UUID.t()) :: {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def set_user_offline(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.set_user_offline/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Mark a user as online and update last_seen_at.
    
    Writes only on a real offline→online transition: reconnects and extra
    tabs/sockets while already online are no-ops, so reconnect storms don't
    hammer the `users` table (and the `after_user_online` hook fires once per
    session, not once per socket).
    
    Returns {:ok, user} on success.
    
  """
  @spec set_user_online(Ecto.UUID.t()) :: {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def set_user_online(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.set_user_online/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The sign-in `user_id`'s session token belongs to, or nil when it is not a
    session of theirs. It stays the same while the browser stays signed in,
    through every token that replaces this one.
    
  """
  @spec sign_in_id(Ecto.UUID.t(), binary() | nil) :: Ecto.UUID.t() | nil
  def sign_in_id(_user_id, _token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Accounts.sign_in_id/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `user_id` is still signed in through the sign-in `sign_in_id`.
  """
  @spec signed_in?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def signed_in?(_user_id, _sign_in_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.signed_in?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Checks whether the user is in sudo mode.
    
    With one argument, the window is the one a sudo form is submitted in:
    `sudo_mode_minutes/0` plus ten minutes to fill the form in. The limit can be
    given as second argument in minutes (negative, as an offset from now).
    
  """
  @spec sudo_mode?(Gamend.Accounts.User.t()) :: boolean()
  def sudo_mode?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.sudo_mode?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec sudo_mode?(Gamend.Accounts.User.t(), integer()) :: boolean()
  def sudo_mode?(_user, _minutes) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.sudo_mode?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    How recently a user must have signed in to open a sudo page (`auth.sudo_mode_minutes`).
  """
  @spec sudo_mode_minutes() :: pos_integer()
  def sudo_mode_minutes() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Accounts.sudo_mode_minutes/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates `last_seen_at` to now for the given user. Fire-and-forget — errors are ignored.
    Call on login (session or JWT) to track activity. Also records the UTC day
    for `Gamend.Analytics` (DAU / retention).
    
  """
  @spec touch_last_seen(Gamend.Accounts.User.t()) :: :ok
  def touch_last_seen(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.touch_last_seen/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Lightweight version of `touch_last_seen/1` that accepts a user ID directly.
    Performs a single UPDATE without loading the full struct first, setting
    `last_seen_at` to now. Fire-and-forget — errors are ignored.
    
    `is_online` is not touched: an offline to online move is `set_user_online/1`'s,
    which tells the user's lobby, party and friends and runs `after_user_online`.
    Written here, the flag came back with none of that, and a game's offline
    mark (a voyage's "disconnected" card) stayed up on a player back online.
    
  """
  @spec touch_last_seen_by_id(Ecto.UUID.t()) :: :ok
  def touch_last_seen_by_id(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Accounts.touch_last_seen_by_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Unlink the device_id from a user's account.
    
    Returns {:ok, user} when successful or {:error, reason}.
    
    Guard: we only allow unlinking when the user will still have at least
    one authentication method remaining (OAuth provider or password).
    This prevents users losing all login methods unexpectedly.
    
  """
  @spec unlink_device_id(Gamend.Accounts.User.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :last_auth_method | Ecto.Changeset.t()}
  def unlink_device_id(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.unlink_device_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Unlink an OAuth provider from a user's account.
    
    provider should be one of :discord, :apple, :google, :facebook, :github, :steam.
    This will return {:ok, user} when successful or {:error, reason}.
    
    Guard: we only allow unlinking when the user will still have at least
    one other social provider remaining. This prevents users losing all
    social logins unexpectedly.
    
  """
  @spec unlink_provider(
          Gamend.Accounts.User.t(),
          :discord | :apple | :google | :facebook | :github | :steam
        ) :: {:ok, Gamend.Accounts.User.t()} | {:error, :last_provider | Ecto.Changeset.t()}
  def unlink_provider(_user, _provider) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.unlink_provider/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates a user with the given attributes.
    
    This function applies the `User.admin_changeset/2` then updates the user and
    broadcasts the update on success. It returns the same tuple shape as
    `Repo.update/1` so callers can pattern-match as before.
    
    ## Attributes
    
    See `t:Gamend.Types.user_update_attrs/0` for available fields.
    
    ## Examples
    
        iex> update_user(user, %{display_name: "NewName"})
        {:ok, %User{}}
    
        iex> update_user(user, %{metadata: %{level: 5}})
        {:ok, %User{}}
    
    `metadata` is the whole map the caller wants, built from `user.metadata`.
    What it changes from that map (keys set, changed or removed) is applied to
    the map as stored now, under the lock `update_user_metadata/2` writes
    under, so a key another writer (core's payments, a plugin) set since the
    caller read `user` stays. Answers `{:error, :not_found}` when the user is
    gone, or the `before_user_update` hook's refusal.
    
  """
  @spec update_user(Gamend.Accounts.User.t(), Gamend.Types.user_update_attrs()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def update_user(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Set the user's avatar URL (`profile_url`). Same cache/broadcast/hook path as
    other profile edits: the `before_user_update` hook is asked first, with
    `%{"profile_url" => url}`, and its refusal comes back as
    `{:error, {:hook_rejected, reason}}`.
    
    For a picture just put in storage use `set_uploaded_avatar/2`, which also
    deletes the picture replaced, or the new one when it is refused.
    
  """
  @spec update_user_avatar(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_user_avatar(_user, _url) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user_avatar/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates the user's display name and broadcasts the change. A
    `before_user_update` hook's refusal comes back as
    `{:error, {:hook_rejected, reason}}`.
    
  """
  @spec update_user_display_name(Gamend.Accounts.User.t(), map()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_user_display_name(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user_display_name/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates the user email using the given token.
    
    If the token matches, the user email is updated and the token is deleted.
    
  """
  @spec update_user_email(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, :transaction_aborted}
  def update_user_email(_user, _token) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user_email/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The code `request_user_email_change/4` emailed: the account takes the
    address it was sent to, as the emailed link does on the settings page.
    
    - `{:error, :invalid_code}` for a wrong, spent or expired code, or no
      change asked for.
    - `{:error, {:locked, seconds}}`: a wrong code counts toward the new
      address's sign-in lockout (`Gamend.Accounts.LoginLockouts`), and the
      failure that locks it voids the code.
    - `{:error, changeset}` when another account took the address meanwhile.
    
  """
  @spec update_user_email_by_code(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, :invalid_code | {:locked, pos_integer()} | Ecto.Changeset.t()}
  def update_user_email_by_code(_user, _code) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user_email_by_code/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Changes a user's `metadata` from the row as it is stored now.
    
    `fun` gets the stored map (`%{}` for none) and answers the new one,
    `:unchanged` to write nothing, or `{:error, reason}` to refuse. It can run
    more than once, so it must only compute.
    
    `metadata` is one map that core (payments), plugins and the host all write
    their own keys into, and a write replaces all of it: a writer that builds the
    map from a user it read earlier puts every other writer's keys back as they
    were then. This reads the row, asks `fun`, runs the `before_user_update` hook
    with no database lock held, and writes under the user's lock only if the
    stored map is still the one `fun` started from. When it is not, it starts
    over, up to 5 times, then answers `{:error, :conflict}`.
    Calls for one user on one node take turns (`Gamend.Lock.Local.in_turn/2`),
    so they do not all read at once and retry in lockstep.
    
    Answers `{:ok, user}` (the stored user when nothing was written),
    `{:error, :not_found}`, the refusal, or the hook's or changeset's error.
    
  """
  @spec update_user_metadata(Ecto.UUID.t(), (map() -> map() | :unchanged | {:error, term()})) ::
          {:ok, Gamend.Accounts.User.t()} | {:error, term()}
  def update_user_metadata(_user_id, _fun) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_user_metadata/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates the user password.
    
    Returns a tuple with the updated user, as well as a list of expired tokens.
    
    ## Examples
    
        iex> update_user_password(user, %{password: ...})
        {:ok, {%User{}, [...]}}
    
        iex> update_user_password(user, %{password: "too short"})
        {:error, %Ecto.Changeset{}}
    
    
  """
  @spec update_user_password(Gamend.Accounts.User.t(), map()) ::
          {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
          | {:error, Ecto.Changeset.t()}
  def update_user_password(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Accounts.update_user_password/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Updates the user's unique username handle and broadcasts the change.
    
    Strict, unlike registration: an invalid or taken username returns
    `{:error, changeset}` with no generated fallback, so the player can pick
    again. Routed through the `before_user_update` hook pipeline, where games
    can forbid changes entirely or reject names (profanity, reserved words):
    its refusal comes back as `{:error, {:hook_rejected, reason}}`.
    
  """
  @spec update_username(Gamend.Accounts.User.t(), map()) ::
          {:ok, Gamend.Accounts.User.t()}
          | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_username(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.update_username/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Sign-up for a visitor who is already playing on an anonymous account: the
    email goes on THAT account, and the confirmation email is queued exactly as
    for a new one. Same account id, so everything it holds stays; the link in the
    email signs in to it on any device and confirms the address.
    
    `{:error, :not_anonymous}` for an account that already has an identity.
    
  """
  @spec upgrade_anonymous_user_and_deliver(
          Gamend.Accounts.User.t(),
          Gamend.Types.user_registration_attrs(),
          (String.t() -> String.t()),
          module()
        ) :: {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
  def upgrade_anonymous_user_and_deliver(_user, _attrs, _confirmation_url_fun, _notifier \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Accounts.User{
               id: 0,
               email: "",
               display_name: nil,
               metadata: %{},
               is_admin: false,
               lobby_id: Enum.random([nil, ""]),
               party_id: Enum.random([nil, ""]),
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Accounts.upgrade_anonymous_user_and_deliver/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns true when the given user is activated or when account activation
    is not required. Returns false only when activation is required **and**
    the user's `is_activated` flag is `false`.
    
  """
  @spec user_activated?(Gamend.Accounts.User.t()) :: boolean()
  def user_activated?(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.user_activated?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether an account with this id exists.
    
    For the contexts that write a row pointing at a user, before they write it.
    SQLite — the default adapter — does not report *which* constraint an
    `INSERT` violated, only that one was violated, so
    `Ecto.Changeset.foreign_key_constraint/2` cannot match it and Ecto raises
    `Ecto.ConstraintError` instead of returning a changeset. The declarations in
    those schemas are therefore decorative on SQLite (the adapter's own docs say
    so), and a bad `user_id` reaching the database surfaced as a 500.
    
    Checking first costs one indexed read and gives the caller a real answer.
    It is not a substitute for the foreign key: the row can still be deleted
    between this and the write. That race ends where it did before, which is why
    the constraint stays declared.
    
    Returns `false` for a malformed id rather than raising, since these ids come
    from request bodies and hook arguments.
    
    Goes through `get_user/1` rather than a bare `Repo.exists?`, because this sits
    on the hot write paths — a currency grant, a score submission — and
    `get_user/1` is cached. A player earning currency during a session was
    authenticated moments ago, so their row is already in the cache and this costs
    nothing; `Repo.exists?` would take a connection from the pool every time.
    Correctness is unchanged: `delete_user/1` invalidates that entry, and a
    `nil` lookup is never cached (`cache_match/1`), so a missing user is re-checked
    against the database each time rather than being remembered as absent.
    
  """
  @spec user_exists?(term()) :: boolean()
  def user_exists?(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.user_exists?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Map of `%{id => %User{}}` for the given ids, for batch name lookups (e.g. admin
    tables that hold only a `user_id`). Nil/duplicate ids are ignored.
    
  """
  @spec users_by_ids([Ecto.UUID.t()]) :: %{required(Ecto.UUID.t()) => Gamend.Accounts.User.t()}
  def users_by_ids(_ids) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Accounts.users_by_ids/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Returns true when `password` matches the user's current password.
    
  """
  @spec valid_password?(Gamend.Accounts.User.t(), term()) :: boolean()
  def valid_password?(_user, _password) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Accounts.valid_password?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Spends the code `request/2` emailed. `:ok` at once, whatever the code, when
    `required?/1` says none is needed.
    
    - `{:error, :email_code_required}` with no code.
    - `{:error, :wrong_code}` for a wrong, spent or expired one.
    - `{:error, {:locked, seconds}}`: a wrong code counts toward the address's
      sign-in lockout (`Gamend.Accounts.LoginLockouts`), and the failure that
      locks it voids the code. With the lockout off, every wrong code voids it,
      so a guess always costs an email, which go out one a minute.
    
  """
  @spec verify_email_code(Gamend.Accounts.User.t(), String.t() | nil) ::
          :ok | {:error, :email_code_required | :wrong_code | {:locked, pos_integer()}}
  def verify_email_code(_user, _code) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: 0

      _ ->
        raise "Gamend.Accounts.verify_email_code/2 is a stub - only available at runtime on Gamend"
    end
  end
end
