# `Gamend.ClientLogs.Event`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/client_logs/event.ex#L1)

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

# `t`

```elixir
@type t() :: %Gamend.ClientLogs.Event{
  __meta__: term(),
  client_at: term(),
  client_session_id: term(),
  data: term(),
  id: term(),
  inserted_at: term(),
  name: term(),
  screen: term(),
  seq: term(),
  user: term(),
  user_id: term()
}
```

---

*Consult [api-reference.md](api-reference.md) for complete listing*
