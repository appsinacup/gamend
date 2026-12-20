defmodule Gamend.Accounts.ChangeApproval do
  @moduledoc """
  What the website asks before an account's ways to sign in change, or the
  account is deleted: a session may be one left open on someone else's desk,
  and a remembered one is weeks old.

  One proof, the first the account can give:

  - the code emailed to its current address (`Gamend.Accounts.EmailCode`),
    where the server asks for one. It stands in for a recent sign-in, since
    signing in by an emailed link proves the same inbox;
  - a recent sign-in (`Gamend.Accounts.sudo_mode?/1`);
  - nothing from an account with no way to sign in again: a guest, also one
    who typed an address nobody has confirmed. A typo there would otherwise
    lock them out of correcting it, and of deleting the account.

  The API asks for the code alone (`EmailCode.verify/2`): a token says nothing
  about when its owner signed in.
  """

  alias Gamend.Accounts
  alias Gamend.Accounts.EmailCode
  alias Gamend.Accounts.User
  alias Gamend.Repo

  @type refusal ::
          :recent_sign_in_required
          | :email_code_required
          | :wrong_code
          | {:locked, pos_integer()}

  @doc """
  Whether `user`, as `Gamend.Accounts.Scope.user/1` resolves them (it carries
  when they signed in), may make the change. Spends the code it takes one of.
  """
  @spec approve(User.t(), String.t() | nil) :: :ok | {:error, refusal()}
  def approve(%User{} = user, code), do: prove(user, code, &EmailCode.verify/2)

  @doc "`approve/2` without spending the code, for a page that posts it on."
  @spec check(User.t(), String.t() | nil) :: :ok | {:error, refusal()}
  def check(%User{} = user, code), do: prove(user, code, &EmailCode.check/2)

  defp prove(%User{id: id} = given, code, by_code) do
    # Straight from the table, as `EmailCode` reads it: a page open since
    # before the account had an address holds one that has none.
    user = Repo.get(User, id) || given

    cond do
      EmailCode.required?(user) -> by_code.(user, code)
      Accounts.sudo_mode?(given) or not signs_in_again?(user) -> :ok
      true -> {:error, :recent_sign_in_required}
    end
  end

  # By an emailed link or a password, which both take a confirmed address, or
  # by a provider.
  defp signs_in_again?(user) do
    EmailCode.confirmed_email?(user) or
      Enum.any?(User.identity_fields() -- [:email], &Map.fetch!(user, &1))
  end
end
