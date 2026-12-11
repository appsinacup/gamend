defmodule Gamend.Repo.Migrations.AddSeatJoinedAtToUsers do
  use Ecto.Migration

  # When a player took their lobby seat and their party seat, written by the
  # same statement that writes `lobby_id` / `party_id`. A leaving host or
  # leader hands over to the member seated longest. Rows seated before this
  # migration have none and fall back to the account's age. Not indexed: it
  # only orders the members of one lobby or party, found by `lobby_id` /
  # `party_id`.
  def change do
    alter table(:users) do
      add :lobby_joined_at, :utc_datetime_usec
      add :party_joined_at, :utc_datetime_usec
    end
  end
end
