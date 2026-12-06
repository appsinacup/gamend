# `Gamend.Accounts.NameSweep`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/name_sweep.ex#L1)

The names taken before a word was on the blocklist
(`Gamend.Chat.Moderation.name_allowed?/1`), which only a change of their
own would otherwise check.

`run/1` lists every username, display name, group title or description
and lobby title the blocklist refuses. With `apply: true` a username is
replaced with a generated one and a display name is cleared, through
`Gamend.Accounts.update_username/2` and `update_user_display_name/2` (the
caches and the live updates as for a player's own change); groups and
lobbies are only listed, for a moderator to rename.

It needs the blocklist loaded, so it runs in the running app, never in a
bare `eval`:

    bin/gamend_host rpc "Gamend.Accounts.NameSweep.run() |> IO.inspect()"
    bin/gamend_host rpc "Gamend.Accounts.NameSweep.run(apply: true) |> IO.inspect()"

Under Mix, `mix gamend.names.sweep [--apply]`.

# `found`

```elixir
@type found() :: %{
  usernames: [{Ecto.UUID.t(), String.t()}],
  display_names: [{Ecto.UUID.t(), String.t()}],
  groups: [{Ecto.UUID.t(), String.t()}],
  lobbies: [{Ecto.UUID.t(), String.t()}],
  changed: non_neg_integer()
}
```

# `run`

```elixir
@spec run(keyword()) :: found()
```

Every name the blocklist refuses, as `{id, name}`, and with `apply: true`
the players' ones changed (`changed` counts them).

---

*Consult [api-reference.md](api-reference.md) for complete listing*
