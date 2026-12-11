defmodule Gamend.Tournaments.Ticker do
  @moduledoc """
  Periodic driver for tournament lifecycles: state transitions, match-ready
  firing, deadline_at sweeps and recurrence spawns (`Gamend.Tournaments.tick/0`).

  Safe in multi-instance deployments: the tick body is serialized cluster-wide
  via `Gamend.Lock`.
  """

  use Gamend.Periodic, first: :timer.seconds(5), what: "tournaments tick"

  use Gamend.Settings.Provider,
    app: :gamend_core,
    group: :tournaments,
    label: "Tournaments"

  setting(:tick_interval_seconds, :integer,
    default: 30,
    doc:
      "Seconds between tournament ticks: state transitions, match-ready, deadline " <>
        "sweeps and recurrence. A round can start or time out up to this late."
  )

  @impl Gamend.Periodic
  def run, do: Gamend.Tournaments.tick()

  @impl Gamend.Periodic
  def every_ms,
    do: :timer.seconds(max(Gamend.Settings.get(__MODULE__, :tick_interval_seconds), 1))
end
