defmodule Gamend.Repo.Migrations.AddSeatedAtToMatchmakingTickets do
  use Ecto.Migration

  # When a matched ticket was given its lobby. `match_id` cannot say it was:
  # deleting the lobby nullifies it, and the ticket then read as one still
  # waiting for its seat. Not indexed: it is only read among one user's
  # tickets, or tickets found by id.
  def change do
    alter table(:matchmaking_tickets) do
      add :seated_at, :utc_datetime_usec
    end
  end
end
