defmodule Gamend.Accounts.EmailCode do
  @moduledoc """
  The owner's approval of a change to how their account signs in: six digits
  emailed to the address it has now.

  A session or an access token says someone signed in once, and a password
  says someone knows it. Neither is the owner, and each was enough to put a new
  way in on the account (another email, a password, a provider, a device id, a
  personal API token), which then outlives the session it was made from. With
  `auth.require_email_verification` on, each of those also takes a code from
  the current inbox.

  Every way in a player can add asks here, through `verify/2`, before it
  writes. A server's own code (a plugin, an admin task) calls the writes
  themselves and is not asked.

  Only a confirmed address is asked. One nobody proved may be a typo, and its
  code would go to a stranger; an account with no address has no inbox to ask.
  """

  import Ecto.Query

  alias Gamend.Accounts.LoginLockouts
  alias Gamend.Accounts.User
  alias Gamend.Accounts.UserNotifier
  alias Gamend.Accounts.UserToken
  alias Gamend.Repo

  require Gamend.Accounts.TokenContext, as: TokenContext

  @resend_seconds 60

  @doc "Whether a change to how `user` signs in takes an emailed code."
  @spec required?(User.t()) :: boolean()
  def required?(%User{} = user) do
    Gamend.Settings.get(Gamend.Accounts, :require_email_verification) == true and
      confirmed_email?(user)
  end

  @doc """
  Emails `user` a code, replacing the one before it.

  - `:ok` also within a minute of the last one, when nothing more is sent and
    that one still works, so a stolen session cannot fill the inbox.
  - `{:error, :email_not_confirmed}` for an account with no confirmed address.
  - `{:error, {:locked, seconds}}` while the address is locked by failures.
  """
  @spec request(User.t(), module()) ::
          :ok | {:error, :email_not_confirmed | {:locked, pos_integer()}}
  def request(%User{id: id}, notifier \\ UserNotifier) do
    user = Repo.get(User, id)

    with {:email, true} <- {:email, user != nil and confirmed_email?(user)},
         :ok <- LoginLockouts.check(user.email) do
      if not sent_lately?(user), do: notifier.deliver_verify_code(user, replace_code(user))
      :ok
    else
      {:email, false} -> {:error, :email_not_confirmed}
      {:locked, seconds} -> {:error, {:locked, seconds}}
    end
  end

  @doc """
  Spends the code `request/2` emailed. `:ok` at once, whatever the code, when
  `required?/1` says none is needed.

  - `{:error, :email_code_required}` with no code.
  - `{:error, :wrong_code}` for a wrong, spent or expired one.
  - `{:error, {:locked, seconds}}`: a wrong code counts toward the address's
    sign-in lockout (`Gamend.Accounts.LoginLockouts`), and the failure that
    locks it voids the code. With the lockout off, every wrong code voids it,
    so a guess always costs an email, which go out one a minute.
  """
  @spec verify(User.t(), String.t() | nil) ::
          :ok | {:error, :email_code_required | :wrong_code | {:locked, pos_integer()}}
  def verify(%User{} = user, code) do
    with {:ok, %User{email: email}, pending} <- match(user, code),
         # The delete is the claim: of two requests with one code, one wins.
         {1, _} <- Repo.delete_all(from(t in UserToken, where: t.id == ^pending.id)) do
      LoginLockouts.clear(email)
      :ok
    else
      :not_required -> :ok
      {:error, reason} -> {:error, reason}
      {0, _} -> {:error, :wrong_code}
    end
  end

  @doc """
  `verify/2` without spending the code, for a page that hands it on to the
  request that does. A wrong one counts all the same.
  """
  @spec check(User.t(), String.t() | nil) ::
          :ok | {:error, :email_code_required | :wrong_code | {:locked, pos_integer()}}
  def check(%User{} = user, code) do
    case match(user, code) do
      {:ok, _user, _pending} -> :ok
      :not_required -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Whether a code emailed to `user`'s address has neither been spent nor expired."
  @spec pending?(User.t()) :: boolean()
  def pending?(%User{id: id}) do
    case Repo.get(User, id) do
      nil -> false
      user -> Repo.exists?(UserToken.pending_verify_code_query(user))
    end
  end

  defp match(%User{id: id} = given, code) do
    # Straight from the table: a page open since before the account had an
    # address holds a user that would not be asked.
    user = Repo.get(User, id) || given
    # Read off an email, so spaces and a dash between the digit groups pass.
    code = String.replace(code || "", ~r/[\s-]/u, "")

    cond do
      not required?(user) -> :not_required
      code == "" -> {:error, :email_code_required}
      true -> match_pending(user, code)
    end
  end

  defp match_pending(%User{email: email} = user, code) do
    with :ok <- LoginLockouts.check(email),
         %UserToken{} = pending <- Repo.one(UserToken.pending_verify_code_query(user)),
         {:match, _pending, true} <- {:match, pending, UserToken.code_matches?(pending, code)} do
      {:ok, user, pending}
    else
      {:locked, seconds} -> {:error, {:locked, seconds}}
      {:match, pending, false} -> wrong_code(email, pending)
      nil -> {:error, :wrong_code}
    end
  end

  defp wrong_code(email, pending) do
    case LoginLockouts.record_failure(email) do
      :ok ->
        if not LoginLockouts.enabled?(), do: void(pending)
        {:error, :wrong_code}

      {:locked, seconds} ->
        void(pending)
        {:error, {:locked, seconds}}
    end
  end

  # Made unmatchable and not deleted: the row is also what `sent_lately?/1`
  # reads, and without it a wrong guess would buy another email at once.
  defp void(%UserToken{id: id}) do
    Repo.update_all(from(t in UserToken, where: t.id == ^id),
      set: [token: :crypto.strong_rand_bytes(32)]
    )
  end

  defp replace_code(user) do
    {code, token} = UserToken.build_verify_code_token(user)

    {:ok, _} =
      Gamend.AfterCommit.transact(fn ->
        Repo.delete_all(codes_query(user))
        Repo.insert(token)
      end)

    code
  end

  defp sent_lately?(user) do
    since = DateTime.add(DateTime.utc_now(:second), -@resend_seconds)

    Repo.exists?(
      from(t in codes_query(user),
        where: t.sent_to == ^user.email and t.inserted_at > ^since
      )
    )
  end

  defp codes_query(user) do
    from(t in UserToken,
      where: t.user_id == ^user.id and t.context == ^TokenContext.verify_code()
    )
  end

  @doc "Whether `user` has an address somebody proved to read."
  @spec confirmed_email?(User.t()) :: boolean()
  def confirmed_email?(%User{email: email, confirmed_at: confirmed_at}),
    do: is_binary(email) and email != "" and confirmed_at != nil
end
