# `Gamend.ClientLogs.Vitals`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/client_logs/vitals.ex#L1)

What a device's frames cost, read from the `vitals` lines a client sends
through its logs, so devices and screens can be ranked by it (Admin →
Vitals).

The lines stay log lines (`Gamend.ClientLogs` emits them like any other);
this keeps their numbers too, one row a run and screen (`client_vitals`):

  * `frames n=… p50=… p95=… p99=… max=… over16=… over33=…` (ms, and the
    share of frames over each budget in %), a stretch of a screen;
  * `open settle=…` (ms from the move to the frame it settled on), a
    screen opened.

Percentiles cannot be merged exactly, so a run's are summed weighted by
the frames each stretch drew, and read back as the frame-weighted mean
(`devices/1`, `screens/1`). Other lines in the category are left as lines.
Rows go with their session (`Gamend.Retention`).

# `t`

```elixir
@type t() :: %Gamend.ClientLogs.Vitals{
  __meta__: term(),
  app_version: term(),
  build: term(),
  client_session_id: term(),
  device_id: term(),
  frames: term(),
  id: term(),
  inserted_at: term(),
  max_ms: term(),
  open_ms_max: term(),
  open_ms_sum: term(),
  opens: term(),
  over16_sum: term(),
  over33_sum: term(),
  p50_sum: term(),
  p95_sum: term(),
  p99_sum: term(),
  platform: term(),
  screen: term(),
  updated_at: term()
}
```

# `category`

```elixir
@spec category() :: String.t()
```

The log category whose lines carry vitals.

# `count_devices`

```elixir
@spec count_devices(keyword()) :: non_neg_integer()
```

How many rows `devices/1`'s filters hold, every page.

# `count_screens`

```elixir
@spec count_screens(keyword()) :: non_neg_integer()
```

How many screens `screens/1`'s filters hold, every page.

# `devices`

```elixir
@spec devices(keyword()) :: [map()]
```

The devices whose frames cost the most: one row an install (`device_id`,
with its platform, version and build), frame-weighted p50, p95 and p99,
the share of frames over 16.7 and 33 ms, the longest frame, the frames and
the runs, slowest p95 first.

`opts`: `:platform`, `:app_version`, `:build` (`""` for any), `:since` (a
`DateTime`; rows updated after it), `:page` and `:page_size` (default 50).

# `options`

```elixir
@spec options() :: %{
  platforms: [String.t()],
  app_versions: [String.t()],
  builds: [String.t()]
}
```

The platforms, versions and builds seen, for the page's filters.

# `parse`

```elixir
@spec parse(String.t()) :: {:frames | :open, map()} | nil
```

The numbers of one entry's message, `{:frames, map}` or `{:open, map}`,
or nil for a line that is neither or carries no frames.

# `record`

```elixir
@spec record(Gamend.ClientLogs.Session.t(), [map()]) :: :ok
```

Keep the numbers of a batch's `vitals` entries (`%{category, screen,
message}` each, as `Gamend.ClientLogs` normalizes them) on their run's row
per screen. Counts move in the database, so two nodes flushing one run's
batches at once lose neither.

# `screens`

```elixir
@spec screens(keyword()) :: [map()]
```

The screens, slowest to open first: how many openings, the mean and the
longest ms to settle, and the frame-weighted p95 and share over 16.7 ms
of the frames drawn on them, across every device `opts` (as `devices/1`)
lets in.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
