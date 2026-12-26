---
icon: hero-arrows-pointing-out-solid
---

# Scaling

## 1 instance vs multiple instances

**Single instance** is the simplest and the default. When you scale out to multiple instances, you typically need:

- A shared database (PostgreSQL recommended)
- A shared cache (Redis recommended)
- The instances connected to each other as one Erlang cluster ([below](#connecting-the-instances))

## Docker Compose (local / self-host)

The default `docker-compose.yml` runs one instance on SQLite.
`docker-compose.multi.yml` is the scaled-out variant: PostgreSQL, Redis and an
nginx proxy in front of the app replicas. It already sets the shared cache, the
shared rate limiter and the cluster. It asks for two secrets, put in `.env` once:

```bash
echo "GAMEND_AUTH_SECRET_KEY_BASE=$(openssl rand -base64 48)" >> .env
echo "RELEASE_COOKIE=$(openssl rand -hex 32)" >> .env

docker compose -f docker-compose.multi.yml up --scale app=3

# set in docker-compose.multi.yml
GAMEND_CACHE_MODE=multi
GAMEND_CACHE_L2=redis
GAMEND_CACHE_REDIS_URL="redis://redis:6379/0"
GAMEND_RATELIMIT_BACKEND=redis
GAMEND_RATELIMIT_REDIS_URL="redis://redis:6379/1"
GAMEND_CLUSTER_DNS_QUERY=app
```

The rate-limit counters sit in their own Redis database (`/1`), so clearing
the cache (`/0`) leaves them alone ([Cache setup](/docs/cache-setup)).

The database adapter is chosen at compile time, so the image has to be built
for Postgres with the `GAMEND_DB_ADAPTER=postgres` build arg (see
[PostgreSQL setup](/docs/postgresql-setup)).

## Connecting the instances

Instances that serve the same players must be connected over Erlang distribution, whatever the cache. Redis shares the cache and the rate limits, nothing else. Over the Erlang connection travel:

- realtime events: a lobby's `user_joined`, a chat message, a `kv_updated` for a player whose socket is on another instance
- presence: who is online, spectator counts
- cache invalidations, which empty the other instances' local copies
- calls to a process a plugin runs once per cluster, such as a [match](/docs/turn-based-matches)

Unconnected instances look healthy: each serves its own players, and two players in one lobby but on two instances hear nothing from each other.

Three things connect them: a node name with an address the others can reach, a cookie they share, and a DNS name that lists them all. The name is asked every 5 seconds, so a new instance joins on its own.

| | A release (the default image) | The `full` image |
|---|---|---|
| Name | `RELEASE_DISTRIBUTION=name` and `RELEASE_NODE=gamend@<its address>` | `GAMEND_ERLANG_NODE=gamend@<its address>` |
| Cookie | `RELEASE_COOKIE` | `RELEASE_COOKIE` |
| The others | `GAMEND_CLUSTER_DNS_QUERY` | `GAMEND_CLUSTER_DNS_QUERY` |

The part before the `@` is the same on every instance. A container learns its address only as it starts, so its command works the name out, as `docker-compose.multi.yml` does. For the default image:

```bash
export RELEASE_DISTRIBUTION=name RELEASE_NODE="gamend@$(hostname -i)"
exec gamend-release-start "$GAMEND_RELEASE"
```

Keep port 4369 and the Erlang ports on a private network: whoever reaches them with the cookie can run code on the server.

The node's name and these variables are on [/admin/system](/admin/system).

## Rate limiting

HTTP rate limiting is enforced per client IP using the Hammer library (ETS backend). It protects against brute-force attacks and API abuse.

Configuration is via environment variables. The server reads the real client IP from CF-Connecting-IP (Cloudflare), Fly-Client-IP, or X-Forwarded-For headers, and only on a request that reached it through a trusted proxy (loopback and private ranges by default, `trusted_proxies` in `GamendWeb.Plugs.RealIp`'s config); a request straight from the internet is counted by its own address.

```bash
GAMEND_RATELIMIT_GENERAL_LIMIT=240
GAMEND_RATELIMIT_GENERAL_WINDOW_MS=60000
GAMEND_RATELIMIT_AUTH_LIMIT=10
GAMEND_RATELIMIT_AUTH_WINDOW_MS=60000
GAMEND_RATELIMIT_WS_LIMIT=60
GAMEND_RATELIMIT_WS_WINDOW_MS=10000
GAMEND_RATELIMIT_DC_LIMIT=300
GAMEND_RATELIMIT_DC_WINDOW_MS=10000

GAMEND_RATELIMIT_BACKEND=redis
GAMEND_RATELIMIT_REDIS_URL=redis://localhost:6379
```

When a client exceeds the limit, the server returns HTTP 429 Too Many Requests with a Retry-After header. With the default ETS backend each node counts separately; set GAMEND_RATELIMIT_BACKEND=redis so limits hold across all instances.

### WebSocket & WebRTC rate limiting

WebSocket channel messages are rate-limited per user (60 messages per 10 seconds by default). When exceeded, the channel is closed with a `rate_limited` error whose `retry_after_ms` says how long to wait before joining again. WebRTC DataChannel messages have a separate, higher limit (300 messages per 10 seconds). Exceeding it disconnects the WebRTC peer connection. An unrecognized WebSocket event gets an `unknown_event` error reply; the channel stays open.
