defmodule Gamend.Repo.Migrations.AddSignInIdToUsersTokens do
  use Ecto.Migration

  # The sign-in a browser session belongs to. A session in use is replaced by a
  # new row while the old one stays good, and logging out ends them all. A
  # session from before starts a sign-in of its own. Not indexed: it is only
  # read among one user's rows, found by `user_id`.
  def change do
    alter table(:users_tokens) do
      add :sign_in_id, :uuid
    end

    execute("UPDATE users_tokens SET sign_in_id = id WHERE context = 'session'", "SELECT 1")
  end
end
