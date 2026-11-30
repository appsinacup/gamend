defmodule Gamend.Repo.Migrations.CreateClientVitals do
  use Ecto.Migration

  # What a run's frames cost on each screen, as numbers: the `vitals` lines a
  # client sends through its logs (`Gamend.ClientLogs.Vitals`), summed per run
  # and screen so devices and screens can be set side by side. One row a run
  # and screen, kept and pruned with its session.
  def change do
    create table(:client_vitals) do
      add :client_session_id, :string, null: false
      add :screen, :string, null: false, default: ""

      # The run's, copied so a ranking reads one table.
      add :device_id, :string, null: false, default: ""
      add :platform, :string, null: false, default: ""
      add :app_version, :string, null: false, default: ""
      add :build, :string, null: false, default: ""

      # Frames drawn, and each percentile and share summed weighted by them:
      # a sum over frames reads back as the frame-weighted mean.
      add :frames, :integer, null: false, default: 0
      add :p50_sum, :float, null: false, default: 0.0
      add :p95_sum, :float, null: false, default: 0.0
      add :p99_sum, :float, null: false, default: 0.0
      add :over16_sum, :float, null: false, default: 0.0
      add :over33_sum, :float, null: false, default: 0.0
      add :max_ms, :float, null: false, default: 0.0

      # Openings of the screen: how many, and the ms to settle summed and at most.
      add :opens, :integer, null: false, default: 0
      add :open_ms_sum, :float, null: false, default: 0.0
      add :open_ms_max, :float, null: false, default: 0.0

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:client_vitals, [:client_session_id, :screen])
    create index(:client_vitals, [:updated_at])
  end
end
