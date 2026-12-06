# `mix gamend.names.sweep`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/mix/tasks/gamend.names.sweep.ex#L1)

`Gamend.Accounts.NameSweep.run/1` under Mix: every username, display
name, group and lobby title the blocklist refuses. Nothing changes without
`--apply`, which gives a refused username a generated one and clears a
refused display name; groups and lobbies are only listed.

    mix gamend.names.sweep
    mix gamend.names.sweep --apply

In a release, `bin/<app> rpc "Gamend.Accounts.NameSweep.run()"`.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
