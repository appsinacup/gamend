defmodule Gamend.ClientLogs.Event do
  @moduledoc """
  One thing a client measured or did, as a row: `name` (`"frames"`,
  `"memory"`, `"screen"`, `"tap"`), the `screen` it happened on, the client's
  `seq` and clock (`client_at`), and `data`, its fields: numbers, flags and short
  text, whatever the client sends under that name. Nothing here knows the
  names or the fields, so a client adds a measurement without a server
  change.

  Written by `Gamend.ClientLogs.ingest/2` for every entry that names an event
  and the policy takes (`events_enabled`, `events_off`); read back per run by
  `Gamend.ClientLogs.session_events/2` for `/admin/logs`. Pruned after
  `events_retention_days`.
  """

  use Gamend.Schema

  @type t :: %__MODULE__{}

  schema "client_events" do
    field :client_session_id, :string
    field :name, :string
    field :screen, :string, default: ""
    field :seq, :integer
    field :client_at, :utc_datetime_usec
    field :data, :map, default: %{}
    belongs_to :user, Gamend.Accounts.User

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
