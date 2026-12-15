# `Gamend.Coalesce`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/coalesce.ex#L1)

Runs a function once for a burst of calls with the same key, for a broadcast
that says "this changed, read it again".

A leaderboard takes a score from every player at once, and each of its
watchers is sent every broadcast: announcing each write is players times
watchers messages. `run/2` runs the first call's function `window_ms/0`
later and drops the ones that arrive meanwhile, so each node sends at most
one message a window for each key.

Nothing is missed: the key is free again before its function runs, so a
change made while it reads schedules another run. The function therefore
reads what it announces when it runs, and captures nothing but an id.

    Gamend.Coalesce.run({:leaderboard, id}, fn ->
      Gamend.Broadcast.publish("leaderboard:" <> id, {:leaderboard_records_changed, id})
    end)

A call inside a transaction counts from its commit (`Gamend.AfterCommit`).
Where the process is not running (a suite that does not start it) the
function runs at once.

# `child_spec`

Returns a specification to start this module under a supervisor.

See `Supervisor`.

# `run`

```elixir
@spec run(term(), (-&gt; any())) :: :ok
```

Runs `fun` (through `Gamend.Async`) within a window, once for all calls with this `key`.

# `start_link`

```elixir
@spec start_link(keyword()) :: GenServer.on_start()
```

# `window_ms`

```elixir
@spec window_ms() :: pos_integer()
```

How long calls with one key are gathered.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
