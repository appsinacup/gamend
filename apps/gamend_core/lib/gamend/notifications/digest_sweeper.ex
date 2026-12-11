defmodule Gamend.Notifications.DigestSweeper do
  @moduledoc """
  Hourly, queues the digest emails that are due
  (`Gamend.Notifications.Digest.sweep/1`). `enabled: false` in the app config
  keeps it supervised but idle, for test suites. Safe on several nodes at
  once: the job is unique per user and group.
  """

  use Gamend.Periodic, first: :timer.minutes(11), what: "notification digest sweep"

  alias Gamend.Notifications.Digest

  @impl Gamend.Periodic
  def run do
    case Digest.sweep() do
      0 -> :ok
      count -> Logger.info("notification digests: queued #{count}")
    end
  end

  @impl Gamend.Periodic
  def every_ms, do: :timer.hours(1)
end
