defmodule Gamend.Accounts.EmailAddress do
  @moduledoc """
  The shape an email address must have, in one place for every changeset that
  takes one (sign-up, an email change, a provider's sign-in, a report).

  The address is plain ASCII as mail services take it:

    * before the `@`, letters, digits and `_ ' + -`, in runs joined by single
      dots (no dot first, last or twice in a row);
    * after it, a domain with at least one dot: labels of letters, digits and
      inner hyphens, ending on a top-level domain of two or more letters.

  `ana@gmail`, `ana@gmail.com.`, `ana..b@gmail.com` and `<ana@gmail.com>` are
  refused here. A looser shape let them through, and the mail service then
  refused them at send time (`550 Invalid recipient address`), so the player
  was told to check an inbox that got nothing.
  """

  import Ecto.Changeset, only: [validate_format: 4]

  @format ~r/\A[a-z0-9_'+-]+(?:\.[a-z0-9_'+-]+)*@(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}\z/i

  @message "must look like name@example.com"

  @doc "Refuses a `field` that is not an address mail can be sent to."
  @spec validate(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate(changeset, field \\ :email) do
    validate_format(changeset, field, @format, message: @message)
  end
end
