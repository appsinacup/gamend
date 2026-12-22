---
icon: hero-wrench-screwdriver-solid
---

# Admin Console

Every operational surface of the server is a LiveView under `/admin`, gated to admin-level accounts. The console is not a separate service: it runs in the same process as the game, reads the same contexts the API reads, and most of what it can do is mirrored as an admin HTTP API for scripting.

## Access

A user with `is_admin` set can open the console; everyone else gets redirected. The gate is enforced twice, on the HTTP request and again on the LiveView socket, so a stale page cannot keep operating after the flag is removed. Admins edit the flag itself on the Users page, which is also where a locked-out colleague's sessions get revoked.

## Players & sessions

| Page | What it does |
|---|---|
| [/admin/users](/admin/users) | Search, sort and edit every account: display name, activation, admin flag, metadata, linked OAuth providers. Per-user token revocation, revoke-all-sessions, delete and bulk delete. |
| [/admin/sessions](/admin/sessions) | Active browser session tokens with context and age. Deleting one signs that browser out; bulk delete signs out many at once. |

## Social

| Page | What it does |
|---|---|
| [/admin/lobbies](/admin/lobbies) | Browse, create, edit and delete lobbies; add or kick members; cancel a stuck ready check. `/admin/lobbies/live` is a realtime lobby browser, admin-only. |
| [/admin/parties](/admin/parties) | The same operations for parties: create, edit, disband, add and kick members. |
| [/admin/groups](/admin/groups) | Group CRUD plus member management — promote, demote and kick from the members drawer. |
| [/admin/blacklist](/admin/blacklist) | Every block in the system, filterable by a user on either side, with force-unblock for support cases. |
| [/admin/friends](/admin/friends) | Friendships and pending requests, with filters and force-remove for relationships stuck in a bad state. |

## Competition

| Page | What it does |
|---|---|
| [/admin/leaderboards](/admin/leaderboards) | Leaderboard CRUD, ending a board, starting a new season from an old one — and full record surgery: add, edit and delete individual scores. |
| [/admin/tournaments](/admin/tournaments) | Tournament CRUD and the force controls: reopen or close registration, force the draw, resolve or finish, cancel. Brackets are browsable per edition. |
| [/admin/matchmaking](/admin/matchmaking) | Live tickets with cancel, plus a "sweep now" that runs the matcher immediately instead of waiting for the next tick. |
| [/admin/quests](/admin/quests) | Quest definition CRUD and per-player intervention: grant a quest, force-complete, force-claim, reset progress, browse everyone's progress. |

## Communication

| Page | What it does |
|---|---|
| [/admin/chat](/admin/chat) | Every message, filterable, with single and bulk delete. |
| [/admin/chat/reports](/admin/chat/reports) | The player-report review queue — review a report and act on it in place. |
| [/admin/chat/filter](/admin/chat/filter) | The word blocklist: add and edit words, import the bundled per-language lists, and test a message against the live filter. |
| [/admin/reports](/admin/reports) | The queue of reports about pages, content and players, filed from `/report` or the API; warn, mute or ban a reported player in place — see the [Reports guide](/docs/reports). |
| [/admin/notifications](/admin/notifications) | Browse, create and delete in-app notifications; send to everyone; see every email and push sent (Sent). |
| [/admin/push](/admin/push) | Registered device tokens, with delete for stale ones and a send form for test pushes. |

## Money

| Page | What it does |
|---|---|
| [/admin/payments](/admin/payments) | Revenue (lifetime, this month, last month, the last 30 days, net of refunds, per currency, by month, provider and product), products and per-provider product mappings, purchase and entitlement listings, and a reconcile action for a Stripe purchase whose webhook was missed. See [Payments](/docs/payments#revenue). |
| [/admin/economy](/admin/economy) | Wallets, item stacks and the ledger, searchable by username as well as user id, with grant and spend forms for currency and items. |

## Data

| Page | What it does |
|---|---|
| [/admin/kv](/admin/kv) | The key-value store: filter, create, edit, delete and bulk delete entries. |
| [/admin/storage](/admin/storage) | Object storage usage, a paginated object list with preview and delete, and a direct upload — the same view whether the backend is local disk or S3/R2. |
| [/admin/results](/admin/results) | Every play (`Gamend.Results`), filtered by kind, status, player and lobby, with each one's duration and stats by event key; one play opens on its events in order. |
| [/admin/retention](/admin/retention) | The configured retention windows, the rows the last sweep affected per class, and a manual prune that runs the sweep immediately instead of waiting for the schedule. |

## System

| Page | What it does |
|---|---|
| [/admin/settings](/admin/settings) | Every declared setting and every variable a loaded plugin declares, with its effective value and where it came from. Read-only, since settings resolve once at boot. Limits are the Limits group, by area; **Changed from default** narrows to what this server overrides. **Download .env** writes them all to a file, secrets in the clear: it asks for the password again (an account that signs in only through a provider needs a recent sign-in instead). |
| [/admin/plugins](/admin/plugins) | The loaded plugins and their status, reload, bundle build, protobuf schema coverage, and calling any exported function: pick a plugin and a function, give it arguments, see the answer and how long it took. |
| [/admin/theme](/admin/theme) | The theme as resolved: branding images and their dark variants, copy, pages, navigation, footer, raw JSON. |
| [/admin/runtime](/admin/runtime) | Read-only introspection of what the code actually loaded: hooks, protobuf messages, channels and realtime events, an ER diagram of the data model, scheduled jobs, advisory locks and migration status. |
| [/admin/system](/admin/system) | Node health: uptime, OTP release, scheduler utilisation, a BEAM memory breakdown, ETS tables and cluster size. Under Services: the database adapter this build runs, the cache levels in force, the cluster and the variables the BEAM reads for it, the TLS certificate, and a test email. |
| [/admin/connections](/admin/connections) | Live connection counts — WebSockets, LiveViews, WebRTC peers — per cluster node, with a filterable per-connection list. |
| [/admin/rate_limiting](/admin/rate_limiting) | Rate-limiter status and live load across the HTTP, auth, WebSocket and WebRTC buckets. See the [Security guide](/docs/security). |
| [/admin/bans](/admin/bans) | Every ban, accounts, IP addresses and chat mutes, active and ended: place one (a preset or a number of days, a reason the player sees, and for a mute its scope and a notice to the player), lift one, filter by kind or target. The dashboard's active mutes link opens the mutes. A user's editor on [/admin/users](/admin/users) bans and lifts that account too, and the users list filters on Banned. See the [Security guide](/docs/security#account-bans). |
| [/admin/geo](/admin/geo) | Traffic by country over 1h/24h/7d/all windows, with the active source shown (MaxMind database or the CF-IPCountry header) and a counter reset. |
| [/admin/logs](/admin/logs) | The in-memory log ring buffer, filterable by level, module, text, source (server vs client) and session — including uploaded client-log sessions with per-session timelines and flagging. A run's page shows a table per client event; each event name is switched on or off for every client here. |
| [/admin/vitals](/admin/vitals) | Devices ranked by what their frames cost (frame-weighted p95, the share of frames over 16.7 and 33 ms) and screens by how long they take to open, from clients' `vitals` log lines, filtered by platform, version, build and window. See [Client logs](/docs/client-logs). |
| [/admin/translations](/admin/translations) | Locale completeness and every translatable string, filterable by domain and status. |
| [/admin/analytics](/admin/analytics) | DAU / WAU / MAU, new users, D1 / D7 / D30 cohort retention (a day counted only once it is over) and payer conversion over the last 30 or 90 days, with tabs for Features, Time (how long accounts spend in the game), Explore, People, Counters and Economy. See [Player analytics](/docs/player-analytics). |
| [/admin/github](/admin/github) | Every installation of the server's GitHub App: which are suspended and which nothing uses any more. Read-only. |

## Mounted alongside

Four routes live next to the console rather than in it:

- **[/admin/dashboard](/admin/dashboard)** — Phoenix LiveDashboard, wired to the server's telemetry. Admin-gated.
- **[/admin/oban](/admin/oban)** — the Oban Web job dashboard, for watching and retrying background jobs. Admin-gated on both the request and the socket.
- **/metrics** — the Prometheus endpoint, gated by loopback or a bearer token rather than an admin session, because a scraper has no cookie. See [Metrics & Observability](/docs/observability).
- **[/api/docs](/api/docs)** — Swagger UI over the OpenAPI spec, behind `GAMEND_FEATURES_OPENAPI`. The admin HTTP mirrors of the console actions are documented there too.

## Reference

- **Admin HTTP API:** [/api/docs](/api/docs) — the scripting mirror of the console actions, under `/api/v1/admin`.
- **Settings:** the [Settings guide](/docs/settings) lists every `GAMEND_*` variable the pages above read.
- **Security:** the [Security & Rate Limiting guide](/docs/security) covers the gates in front of all of this.
