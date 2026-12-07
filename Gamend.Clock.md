# `Gamend.Clock`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/clock.ex#L1)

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

# `local`

```elixir
@spec local(DateTime.t()) :: DateTime.t()
```

`utc` (default now) on the server's clock.

# `to_utc`

```elixir
@spec to_utc(NaiveDateTime.t()) :: DateTime.t()
```

The UTC instant a wall-clock time on the server's clock names. In a gap
(clocks jumped forward) the first moment after it; when the hour repeats,
its first pass.

# `validate!`

```elixir
@spec validate!() :: :ok
```

Raises at boot when the configured zone is not one the database knows.

# `zone`

```elixir
@spec zone() :: String.t()
```

The server's time zone, an IANA name (`"Etc/UTC"` by default).

---

*Consult [api-reference.md](api-reference.md) for complete listing*
