# `Gamend.Bans.Sync`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/bans/sync.ex#L1)

Keeps the node-local ban table (`Gamend.Bans.Cache`) in step with the
database and the other app instances (`Gamend.CacheSync`).

Ended bans are kept as history and deleted by `Gamend.Retention`, so there is
no sweep here: `Cache.active?/1` drops an expired entry as it reads it.

# `child_spec`

Returns a specification to start this module under a supervisor.

See `Supervisor`.

# `start_link`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
