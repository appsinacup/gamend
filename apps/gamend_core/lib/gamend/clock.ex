defmodule Gamend.Clock do
  @moduledoc """
  The game's calendar: the one time zone the whole server's periods follow.

  Quest resets (`Gamend.Quests`), scheduled hook jobs (`Gamend.Schedule`) and
  repeating tournaments (`Gamend.Tournaments`, `recur`) read their day, week,
  month and cron hour here. UTC by default; a game whose players live in one
  place sets its zone so everyone turns over at that midnight:

      config :gamend_core, Gamend.Clock, time_zone: "Asia/Shanghai"

  or `GAMEND_CLOCK_TIME_ZONE=Asia/Shanghai`. An unknown zone stops the boot
  (`validate!/0`).

  Only the calendar moves. Every stored and sent timestamp stays UTC, and so
  do quest windows (`starts_at`/`ends_at`) and the admin analytics' days.
  `config :gamend_core, :quest_clock, :player` still reads quests on each
  player's own zone; a player whose zone is unknown falls back to this one.

  A zone with daylight saving has a missing hour in spring and a doubled one
  in autumn: a cron job at 02:30 is skipped on the first night and runs twice
  on the second, and a tournament due in the missing hour starts just after it.
  """

  use Gamend.Settings.Provider,
    app: :gamend_core,
    group: :clock,
    label: "Clock"

  alias Gamend.Accounts.TimeZone

  @utc "Etc/UTC"
  @db Tz.TimeZoneDatabase

  setting(:time_zone, :string,
    default: @utc,
    doc:
      "IANA time zone of the game's calendar (Asia/Shanghai): quest resets, scheduled " <>
        "hook jobs and repeating tournaments turn over on its midnight and hours. " <>
        "Timestamps stay UTC."
  )

  @doc "The server's time zone, an IANA name (`\"Etc/UTC\"` by default)."
  @spec zone() :: String.t()
  def zone, do: Gamend.Settings.get(__MODULE__, :time_zone) || @utc

  @doc "`utc` (default now) on the server's clock."
  @spec local(DateTime.t()) :: DateTime.t()
  def local(utc \\ DateTime.utc_now()), do: TimeZone.local(zone(), utc)

  @doc """
  The UTC instant a wall-clock time on the server's clock names. In a gap
  (clocks jumped forward) the first moment after it; when the hour repeats,
  its first pass.
  """
  @spec to_utc(NaiveDateTime.t()) :: DateTime.t()
  def to_utc(%NaiveDateTime{} = naive) do
    case DateTime.from_naive(naive, zone(), @db) do
      {:ok, local} -> DateTime.shift_zone!(local, @utc, @db)
      {:ambiguous, first, _second} -> DateTime.shift_zone!(first, @utc, @db)
      {:gap, _before, just_after} -> DateTime.shift_zone!(just_after, @utc, @db)
    end
  end

  @doc "Raises at boot when the configured zone is not one the database knows."
  @spec validate!() :: :ok
  def validate! do
    zone = zone()

    if TimeZone.valid?(zone) do
      :ok
    else
      raise ArgumentError,
            "Unknown time zone #{inspect(zone)} in clock.time_zone (GAMEND_CLOCK_TIME_ZONE). " <>
              "Use an IANA name such as \"Asia/Shanghai\" or \"Etc/UTC\"."
    end
  end
end
