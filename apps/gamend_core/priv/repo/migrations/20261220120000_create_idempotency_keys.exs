defmodule Gamend.Repo.Migrations.CreateIdempotencyKeys do
  @moduledoc """
  `idempotency_keys`: one row per call a client sent with an idempotency key
  (`Gamend.Idempotency`), holding the reply so a retry gets it back instead of
  running the action again.

  `key_hash` is a SHA-256 of the caller, the scope and the client's key, so a
  long path or key never meets an index size limit. Its unique index is the
  rule that one key runs once. Kept for
  `GAMEND_RETENTION_IDEMPOTENCY_KEYS_HOURS`.
  """

  use Ecto.Migration

  def change do
    create table(:idempotency_keys) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :key_hash, :binary, null: false
      add :scope, :string, null: false
      add :fingerprint, :binary, null: false
      add :status, :string, null: false
      add :reply, :binary

      timestamps(type: :utc_datetime)
    end

    create unique_index(:idempotency_keys, [:user_id, :key_hash])
    create index(:idempotency_keys, [:inserted_at])
  end
end
