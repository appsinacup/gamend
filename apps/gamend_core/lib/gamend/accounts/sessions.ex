defmodule Gamend.Accounts.Sessions do
  @moduledoc """
  Signing in and staying signed in: session and magic-link tokens, the emails
  that carry them, and listing or revoking a user's sessions.

  Split out of `Gamend.Accounts`, which still exposes every function here under
  the same name. Revoking *every* token on a credential change stays there, next
  to the writes that trigger it.
  """

  import Ecto.Query, warn: false
  use Nebulex.Caching, cache: Gamend.Cache
  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Accounts.UserNotifier
  alias Gamend.Accounts.UserToken
  alias Gamend.Repo

  require Gamend.Quests.ReportedEvent, as: ReportedEvent
  require Gamend.Accounts.IntervalUnit, as: IntervalUnit
  require Gamend.Accounts.TokenContext, as: TokenContext

  @doc """
  Generates a session token.

  `replaces` is the session token the browser holds now, if any. When it is
  this user's, the new one continues the same sign-in, so `end_sign_in/1` ends
  both.
  """
  @spec generate_user_session_token(User.t(), binary() | nil) :: binary()
  def generate_user_session_token(user, replaces \\ nil) do
    {token, user_token} = UserToken.build_session_token(user, sign_in_id(user.id, replaces))
    Repo.insert!(user_token)
    Accounts.touch_last_seen(user)
    token
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  @spec get_user_by_session_token(binary()) :: {User.t(), DateTime.t()} | nil
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Gets the user with the given magic link token.
  """
  @spec get_user_by_magic_link_token(String.t()) :: User.t() | nil
  def get_user_by_magic_link_token(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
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
          {:ok, {User.t(), [UserToken.t()]}} | {:error, :not_found | Ecto.Changeset.t() | term()}
  def login_user_by_magic_link(token) do
    {:ok, query} = UserToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
      {%User{confirmed_at: nil} = user, _token} ->
        confirm_and_log_in(user)

      {user, token} ->
        Repo.delete!(token)
        logged_in(user)
        {:ok, {user, []}}

      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  An account not yet confirmed, signed in by proof of its inbox (a magic
  link, or the emailed code of `Gamend.Accounts.login_user_by_code/2`):
  confirmed, its password and device id dropped and every token revoked.
  Dropping them is what makes confirming safe (case 3 of
  `login_user_by_magic_link/1`); a user without either is unchanged by it.
  """
  @spec confirm_and_log_in(User.t()) ::
          {:ok, {User.t(), [UserToken.t()]}} | {:error, Ecto.Changeset.t() | term()}
  def confirm_and_log_in(user) do
    result =
      user
      |> User.claim_changeset()
      |> Accounts.update_user_and_delete_all_tokens()

    with {:ok, {user, _tokens}} <- result, do: logged_in(user)
    result
  end

  @doc "What a sign-in sets off, off the request: the hook and the quest event."
  @spec logged_in(User.t()) :: :ok
  def logged_in(user) do
    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_user_logged_in, [user])
      Gamend.Quests.report_event(user.id, ReportedEvent.login())
    end)

    :ok
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm_email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  @spec deliver_user_update_email_instructions(
          User.t(),
          String.t() | nil,
          (String.t() -> String.t()),
          keyword()
        ) :: {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_user_update_email_instructions(
        %User{} = user,
        current_email,
        update_email_url_fun,
        opts \\ []
      )
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")
    notifier = Keyword.get(opts, :notifier, UserNotifier)

    Repo.insert!(user_token)
    url = update_email_url_fun.(encoded_token)

    if Keyword.get(opts, :code, false) do
      notifier.deliver_update_email_instructions(user, url, change_code(user, current_email))
    else
      notifier.deliver_update_email_instructions(user, url)
    end
  end

  # The six digits a client types beside the link: the one code the change
  # waits on, any earlier one dropped with it.
  defp change_code(user, current_email) do
    {code, code_token} = UserToken.build_change_email_code_token(user, current_email)

    {:ok, _} =
      Gamend.AfterCommit.transact(fn ->
        Repo.delete_all(
          from(t in UserToken,
            where: t.user_id == ^user.id and t.context == ^code_token.context
          )
        )

        Repo.insert(code_token)
      end)

    code
  end

  @doc """
  Delivers the magic link login instructions to the given user.
  """
  @spec deliver_login_instructions(User.t(), (String.t() -> String.t())) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_login_instructions(%User{} = user, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, ReportedEvent.login())
    Repo.insert!(user_token)
    UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
  end

  @doc """
  The sign-in `user_id`'s session token belongs to, or nil when it is not a
  session of theirs. It stays the same while the browser stays signed in,
  through every token that replaces this one.
  """
  @spec sign_in_id(Ecto.UUID.t(), binary() | nil) :: Ecto.UUID.t() | nil
  def sign_in_id(_user_id, nil), do: nil

  def sign_in_id(user_id, token) when is_binary(token) do
    Repo.one(
      from(t in UserToken,
        where:
          t.token == ^token and t.context == ^TokenContext.session() and t.user_id == ^user_id,
        select: t.sign_in_id
      )
    )
  end

  @doc "Whether `user_id` is still signed in through the sign-in `sign_in_id`."
  @spec signed_in?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def signed_in?(user_id, sign_in_id) do
    days = UserToken.session_validity_in_days()

    user_id
    |> sign_in_sessions(sign_in_id)
    |> where([t], t.inserted_at > ago(^days, ^IntervalUnit.day()))
    |> Repo.exists?()
  end

  @doc """
  Ends the sign-in a session token belongs to: every session of it, and with
  them the API tokens handed to that browser's game (`signed_in?/2`). Answers
  the sessions it deleted, whose sockets are the caller's to disconnect.
  """
  @spec end_sign_in(binary()) :: [%{token: binary()}]
  def end_sign_in(token) do
    session =
      from(t in UserToken,
        where: t.token == ^token and t.context == ^TokenContext.session(),
        select: {t.user_id, t.sign_in_id}
      )

    case Repo.one(session) do
      nil ->
        []

      {user_id, sign_in_id} ->
        rows =
          Repo.all(
            from(t in sign_in_sessions(user_id, sign_in_id), select: map(t, [:id, :token]))
          )

        ids = Enum.map(rows, & &1.id)

        from(t in UserToken, where: t.id in ^ids)
        |> Repo.in_lock_order(:update)
        |> Repo.delete_all()

        Enum.each(ids, &Gamend.Cache.invalidate({:accounts, :user_token, &1}))
        rows
    end
  end

  defp sign_in_sessions(user_id, sign_in_id) do
    from(t in UserToken,
      where:
        t.user_id == ^user_id and t.context == ^TokenContext.session() and
          t.sign_in_id == ^sign_in_id
    )
  end

  @doc false
  @spec get_user_token(Ecto.UUID.t()) :: UserToken.t() | nil
  @decorate cacheable(
              key: {:accounts, :user_token, id},
              match: &Accounts.cache_match/1,
              opts: [ttl: 60_000]
            )
  def get_user_token(id) do
    Repo.get_uuid(UserToken, id)
  end

  @doc false
  @spec get_user_token!(Ecto.UUID.t()) :: UserToken.t()
  def get_user_token!(id) do
    case get_user_token(id) do
      %UserToken{} = token -> token
      nil -> raise Ecto.NoResultsError, queryable: UserToken
    end
  end

  @doc false
  @spec delete_user_token(UserToken.t()) ::
          {:ok, UserToken.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def delete_user_token(%UserToken{} = token) do
    # The token may come from the cache, and a sign-out or a revoke deletes
    # tokens with one query that leaves each cached copy behind.
    case Repo.rescue_stale(:not_found, fn -> Repo.delete(token) end) do
      {:error, %Ecto.Changeset{}} = error ->
        error

      result ->
        _ = Gamend.Cache.invalidate({:accounts, :user_token, token.id})
        result
    end
  end

  @doc """
  Lists tokens for a given user, optionally filtered by context.
  """
  @spec list_user_tokens(Ecto.UUID.t(), keyword()) :: [UserToken.t()]
  def list_user_tokens(user_id, opts \\ []) when is_binary(user_id) do
    context = Keyword.get(opts, :context)

    from(t in UserToken, where: t.user_id == ^user_id, order_by: [desc: t.inserted_at])
    |> then(fn q ->
      if context, do: where(q, [t], t.context == ^context), else: q
    end)
    |> Repo.all()
  end

  @doc """
  Counts tokens for a given user.
  """
  @spec count_user_tokens(Ecto.UUID.t()) :: non_neg_integer()
  def count_user_tokens(user_id) when is_binary(user_id) do
    from(t in UserToken, where: t.user_id == ^user_id, select: count())
    |> Repo.one()
  end

  @doc """
  A user's browser session tokens, as `[%{token: binary}]`: what
  `GamendWeb.UserAuth.disconnect_sessions/1` takes to close their open pages.
  """
  @spec session_tokens(Ecto.UUID.t()) :: [%{token: binary()}]
  def session_tokens(user_id) when is_binary(user_id) do
    from(t in UserToken,
      where: t.user_id == ^user_id and t.context == ^TokenContext.session(),
      select: %{token: t.token}
    )
    |> Repo.all()
  end

  @doc """
  Revokes all session tokens for a user (mass logout).
  """
  @spec revoke_all_user_sessions(Ecto.UUID.t()) :: {non_neg_integer(), nil}
  def revoke_all_user_sessions(user_id) when is_binary(user_id) do
    token_ids =
      from(t in UserToken,
        where: t.user_id == ^user_id and t.context == ^TokenContext.session(),
        select: t.id
      )
      |> Repo.all()

    result =
      from(t in UserToken, where: t.user_id == ^user_id and t.context == ^TokenContext.session())
      |> Repo.in_lock_order(:update)
      |> Repo.delete_all()

    Enum.each(token_ids, fn id ->
      _ = Gamend.Cache.invalidate({:accounts, :user_token, id})
    end)

    result
  end
end
