# `Gamend.CacheSync`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/cache_sync.ex#L1)

A node-local ETS mirror kept in step with the database and the other app
instances: `use Gamend.CacheSync, cache: Cache, tag: :bans, what: "..."`.

After init it loads the table (`load/0`, the cache's `load_persisted/0`
unless overridden); afterwards it applies the changes other instances
broadcast on `cache.topic/0` as `{tag, event, payload, from_node}`. Events
from this node are skipped: the writer already applied them.

The first load runs in `handle_continue` and retries rather than failing
the boot: `init/1` must not couple startup to the database being reachable
(a rolling restart on an unmigrated table). Every failed attempt logs an
error, so a missing table stays visible. `config :gamend_core, Module,
enabled: false` keeps it idle (tests drive the cache directly: there is no
sandbox connection for this process).

---

*Consult [api-reference.md](api-reference.md) for complete listing*
