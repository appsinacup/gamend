# `Gamend.Periodic`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/periodic.ex#L1)

A supervised job run on a timer: `use Gamend.Periodic, first: ms, what: "..."`
and define `run/0` (the job) and `every_ms/0` (the wait after each run).

The first run comes `first` ms after boot; each next one `every_ms/0` after
the last ended. A run that raises is logged and the timer goes on.
`config :gamend_core, Module, enabled: false` keeps it supervised but idle
(test suites: the job has no sandbox connection to check out).

# `every_ms`

```elixir
@callback every_ms() :: pos_integer()
```

The wait after a run, in ms.

# `run`

```elixir
@callback run() :: term()
```

The job.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
