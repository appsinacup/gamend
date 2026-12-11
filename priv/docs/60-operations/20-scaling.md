---
icon: hero-arrows-pointing-out-solid
---

# Scaling

## 1 instance vs multiple instances

**Single instance** is the simplest and the default. When you scale out to multiple instances, you typically need:

- A shared database (PostgreSQL recommended)
- A shared cache (Redis recommended since L2 doesn't require Erlang distribution)

## Docker Compose (local / self-host)

The default `docker-compose.yml` runs one instance on SQLite.
`docker-compose.multi.yml` is the scaled-out variant: PostgreSQL, Redis and an
nginx proxy in front of the app replicas. It already sets the shared cache and
the shared rate limiter:

```bash
docker compose -f docker-compose.multi.yml up --scale app=3

# set in docker-compose.multi.yml
GAMEND_CACHE_MODE=multi
GAMEND_CACHE_L2=redis
GAMEND_CACHE_REDIS_URL="redis://redis:6379/0"
GAMEND_RATELIMIT_BACKEND=redis
GAMEND_RATELIMIT_REDIS_URL="redis://redis:6379/1"
```

The rate-limit counters sit in their own Redis database (`/1`), so clearing
the cache (`/0`) leaves them alone ([Cache setup](/docs/cache-setup)).

The database adapter is chosen at compile time, so the image has to be built
for Postgres with the `GAMEND_DB_ADAPTER=postgres` build arg (see
[PostgreSQL setup](/docs/postgresql-setup)).

If you want to use `GAMEND_CACHE_L2=partitioned` under Compose, you also need to configure Erlang distribution + node discovery for your app containers.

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
