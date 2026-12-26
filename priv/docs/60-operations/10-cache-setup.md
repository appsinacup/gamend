---
icon: hero-archive-box-solid
---

# Cache Setup

## Defaults

By default, production runs a single-level cache. Nebulex Local stores entries
in Erlang ETS tables in the app node's memory. Each node has its own tables.

```bash
GAMEND_CACHE_ENABLED=true
GAMEND_CACHE_MODE=single
GAMEND_CACHE_L2=partitioned
GAMEND_CACHE_REDIS_POOL_SIZE=10
```

Tip: `GAMEND_CACHE_L2` only matters when `GAMEND_CACHE_MODE=multi`.

## Single instance (recommended default)

Use a single local cache level:

```bash
GAMEND_CACHE_MODE=single
# optional: GAMEND_CACHE_ENABLED=false (bypass caching)
```

## Multiple instances (near-cache)

Enable a two-level cache: L1 local + L2 shared/sharded.

```bash
GAMEND_CACHE_MODE=multi
# Choose one L2:
GAMEND_CACHE_L2=redis
GAMEND_CACHE_REDIS_URL="redis://:password@host:6379/0"
# OR
GAMEND_CACHE_L2=partitioned
```

`GAMEND_CACHE_REDIS_URL` takes TLS and ACL credentials in the URL: `rediss://`
connects over TLS, and `redis://user:password@host:6379/0` signs in as an ACL
user (`Redix.URI`). Without it the cache falls back to `GAMEND_CLUSTER_REDIS_URL`; with neither set,
`GAMEND_CACHE_L2=redis` fails the boot.

Redis stores entries in a shared Redis server. Partitioned L2 shards entries
across the app nodes' ETS tables and uses Erlang distribution to reach each
key's owner.

With either shared L2, `incr`, `decr`, `put_new`, and `replace` use the shared
entry and evict the local copy. The next local read refills from L2. Nodes that
receive a version or generation invalidation reload the shared count.

Give the cache its own Redis database. Clearing the entire cache, including when
seeding demo data, clears that Redis database. If you also use Redis rate limiting,
set `GAMEND_RATELIMIT_REDIS_URL` to a different database, for example
`redis://:password@host:6379/1` when the cache uses `/0`.
If Redis ACLs restrict commands, allow `EVAL` for counter updates and
conditional bulk writes.

### Redis counters and L1 eviction

Redis counters use signed 64-bit integers. A counter read from Redis after L1
eviction keeps its integer type. Decimal strings stored as cache values keep
their string type on new writes. A canonical decimal string written as raw bytes
by an earlier release can be read as an integer until the entry is rewritten.

Counter updates are atomic in Redis, including initialization on a miss.

## Partitioned cache setup (Erlang cluster for partitioned L2)

If you use `GAMEND_CACHE_L2=partitioned`, nodes must be able to connect to each other via Erlang distribution.

```bash
RELEASE_DISTRIBUTION=name
RELEASE_NODE="myapp@fully-qualified-ip"
RELEASE_COOKIE="a_shared_secret_cookie"
GAMEND_CLUSTER_DNS_QUERY="a DNS name that resolves to all peer nodes"
```

**Notes:** All nodes must share the same `RELEASE_COOKIE`, and each node must have a unique `RELEASE_NODE`. `GAMEND_CACHE_L2=redis` itself needs no Erlang cluster, but several instances do, whatever the cache: realtime events and cache invalidations travel over it ([Connecting the instances](/docs/scaling#connecting-the-instances)).
