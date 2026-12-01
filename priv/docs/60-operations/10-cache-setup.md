---
icon: hero-archive-box-solid
---

# Cache Setup

## Defaults

By default, production runs a single-level local cache (fastest for a single instance).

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

Redis is shared across nodes. Partitioned requires Erlang clustering between nodes.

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

An increment and its initial value are applied atomically in Redis. The
multi-level cache still operates on each level independently. If a key exists
only in L2, a multi-level `incr` can start from its default in L1 while incrementing
the existing counter in L2. On the same L1 miss, `put_new` can leave its rejected
value in L1, and `replace` can return `false` after updating L2.

## Partitioned cache setup (Erlang cluster for partitioned L2)

If you use `GAMEND_CACHE_L2=partitioned`, nodes must be able to connect to each other via Erlang distribution.

```bash
RELEASE_DISTRIBUTION=name
RELEASE_NODE="myapp@fully-qualified-ip"
RELEASE_COOKIE="a_shared_secret_cookie"
GAMEND_CLUSTER_DNS_QUERY="a DNS name that resolves to all peer nodes"
```

**Notes:** All nodes must share the same `RELEASE_COOKIE`, and each node must have a unique `RELEASE_NODE`. If you use `GAMEND_CACHE_L2=redis`, you typically do not need Erlang clustering.
