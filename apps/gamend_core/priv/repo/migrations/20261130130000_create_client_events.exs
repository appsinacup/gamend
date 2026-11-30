defmodule Gamend.Repo.Migrations.CreateClientEvents do
  @moduledoc """
  `client_events`: a client's measurements and moves as rows, one per entry
  that names an event (`Gamend.ClientLogs.Event`): a screen's frames, its
  memory, a screen shown, a button pressed. The line still goes to the log
  stream; the row is what can be read back as a table per run and queried.
  Kept for `GAMEND_CLIENT_LOGS_EVENTS_RETENTION_DAYS`.
  """

  use Ecto.Migration

  def change do
    create table(:client_events) do
      # The run's client-generated id, as `client_session_lobbies` keys it:
      # a batch writes its events without first resolving the session row.
      add :client_session_id, :string, null: false
      add :user_id, references(:users, on_delete: :nilify_all)
      add :name, :string, null: false
      add :screen, :string, null: false, default: ""
      add :seq, :integer
      # The client's clock, kept as sent.
      add :client_at, :utc_datetime_usec
      add :data, :map, null: false, default: %{}

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:client_events, [:client_session_id, :inserted_at])
    create index(:client_events, [:name, :inserted_at])
    create index(:client_events, [:inserted_at])
  end
end
