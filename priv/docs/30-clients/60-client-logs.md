---
icon: hero-document-text-solid
---

# Client Logs & Sessions

Game clients upload batches of log entries over plain HTTP; the server re-emits each line into its own log stream and keeps one `client_sessions` row per run as an index. Client and server lines land in the same place under the same session id, so one search returns both halves of a failure: what the client thought it asked for, and what the server actually did.

## What a client session is

A session is one run of the game. The client generates the id itself (the Godot SDK uses 16 crypto-random bytes, hex-encoded) and never reuses it across runs. Three things carry it:

- `x-gamend-session`: a header on every HTTP request
- `client_session`: a WebSocket connect param
- the uploaded log batches themselves

The durable row records the run (who, which platform and build, which lobbies, how many warnings and errors), not the lines. Those leave through `Logger` to whatever the host already runs: stdout, the rotating file, an aggregator.

Uploading works without authentication, deliberately: the failures most worth capturing happen before a client has a token. An anonymous session is adopted by the user the first time the same run uploads with a bearer token, and from then on the id is owner-bound: a batch for someone else's session is refused with `403`.

## One timeline, not two

Every re-emitted client line carries a logfmt prefix naming its session:

```text
[client] session=0f1e2d3c user=9ab3 level=info cat=game lobby=77c1 screen=boat seq=42 | Game starting
```

`GamendWeb.Plugs.ClientSession` stamps the same id into `Logger` metadata for every server line produced while serving that client: HTTP requests via the header, channels via the connect param. A search for `session=<id>` in your log store (or on `/admin/logs`) returns the client's lines and the server lines written while serving it, interleaved.

## Enabling it

Collection is off by default, and the server decides what is collected: clients fetch a policy at startup (`GET /api/v1/client_logs/policy`) and discard everything below the floor on the device, so unused verbosity costs nothing.

```json
{"data": {"enabled": true, "level": "info", "categories": {"perf": "off"},
          "batch_max": 200, "message_max_bytes": 2000,
          "events": {"enabled": true, "off": [], "data_max_keys": 48}}}
```

An upload answers `202` with `{"data": {"accepted", "dropped", "errors", "client_session_id"}}`. A refusal is `invalid_batch` (400), `session_forbidden` (403, the run belongs to another user) or `collection_disabled` (503: back off and retry later).

The knobs live in the `client_logs` settings group: `GAMEND_CLIENT_LOGS_ENABLED`, `GAMEND_CLIENT_LOGS_LEVEL`, and per-category overrides in `GAMEND_CLIENT_LOGS_CATEGORY_LEVELS` (`perf:off,network:warn`). See the [Settings](/docs/settings) guide. Changes take effect on each client's next policy fetch, no new build. One interaction worth knowing: client lines re-enter the server's own `Logger` (only client `warn`/`error` map to those levels; everything lower is emitted at `info`), so a host whose `Logger` runs at `:warning` drops client `info` no matter what the policy says. The admin page warns about this rather than showing an empty list.

In Godot, enabling is two lines. The SDK owns the id, the header, the socket param, batching, retry and crash spooling:

```gdscript
gamend_api.start_logs()
DebugLog.log_added.connect(gamend_api.logs.submit)
```

`gamend_api.logs` is a `GamendLogs` node whose `submit(entry)` takes any dictionary with a `message`, plus optional `severity` (0–4, trace to error), `category`, `lobby_id` and `screen`. See the [Godot SDK](/docs/godot-sdk) guide for what each session records about the device.

## Batch upload from any client

The endpoint itself is language-agnostic: `POST /api/v1/client_logs` with a `session` map describing the run and up to 200 `entries`:

```json
{"session": {"client_session_id": "0f1e2d3c...", "platform": "windows",
             "app_version": "1.4.2", "build": "release"},
 "entries": [{"seq": 42, "at": 1756200000.5, "level": "info",
              "category": "game", "message": "Game starting",
              "lobby_id": "", "screen": "boat"}]}
```

- `client_session_id` is required, 8–128 bytes. The rest of the session description is only read when the row is first created, so send it on the first batch and just the id afterwards.
- `seq` is a per-session counter. The server keeps the high-water mark; a gap means entries were lost (ring-buffer overrun, a batch that never arrived) and shows up in the session's `dropped` count. A lossy session that reports itself as lossy is recoverable, one that looks quiet is not.
- `level` is `trace`, `debug`, `info`, `warn` or `error`; `at` is unix seconds by the client's clock, kept as sent.
- Messages are clamped to 2000 bytes, folded onto one line, and unmistakable secrets (JWTs, `token=...` assignments) are redacted on arrival.

## Events: measurements and moves as rows

An entry may name an event instead of, or beside, its message: `name` (lowercase, `[a-z][a-z0-9_.]*`, up to 64) and `data`, its fields. The server keeps it as a row of the run's events (`client_events`) as well as writing the line, which is then the name and its fields when no message came:

```json
{"seq": 7, "at": 1756200000.5, "level": "info", "category": "vitals",
 "screen": "home", "name": "frames", "data": {"fps": 59.8, "p95": 9.4, "n": 3600}}
```

- `data` holds numbers, booleans and strings up to 128 bytes, at most `data_max_keys` (48) of them; anything else is left out.
- The server knows no event and no field: a client adds a measurement (a screen's frames, memory, a tap, a request's time) and it shows on the run's page, a table per name with a column per field, with no server change.
- Each event is switched on or off for every client on `/admin/logs` (Client sessions, Events: every name sent in the last 30 days, with its count), live: the server drops an off one at once, and clients hear it in the policy's `events.off` at their next fetch. `GAMEND_CLIENT_LOGS_EVENTS_OFF` (`tap,net`) holds names off for good, past the page's switches; `GAMEND_CLIENT_LOGS_EVENTS_ENABLED` (default on) keeps rows at all.
- Read back with `Gamend.ClientLogs.session_events/2`, or with SQL: `client_events` has `client_session_id`, `user_id`, `name`, `screen`, `seq`, `client_at` (the client's clock) and `data` (JSON).

Success is `202` with `{"data": {"accepted": 12, "dropped": 0, "errors": 1, "client_session_id": "0f1e2d3c..."}}`. A `503` means collection is disabled: back off and retry later; `403` means the session belongs to another user; `400` a malformed batch.

## The Balaur SDK ships them for you

A Balaur game puts the addon's `log_sink.bs` on a node that lives as long as the game. It reads every line the engine logs (a script's `log::info/warn/error`, the engine's own warnings and errors, a script call that failed) and uploads them as the policy asks. It is woken when lines are logged, never every frame:

- The policy is asked at launch, on return from the background, and again after 30 s without an answer. The floor and each category's own level decide what goes; `off` drops a category.
- A line's leading `[category]` files it under that category, and `[category@screen]` names its screen too. Any other line goes under its tag (`script`, or the engine's crate), on the screen the game last named with `logs::at_screen`.
- An error sends what is held at once, so the session is flagged while the run is still going. Otherwise a batch goes at `flush_at` lines (50) or within `flush_every` seconds (10), and when the app is put away.
- The run id is `core::run_id`, the `x-gamend-session` every call sends, so client and server lines share it. A `403` moves the rest to a new run (`core::new_run`); a `503` holds the lines and asks for the policy again.
- What was not sent is kept in the `gamend_logs` save slot (the last five runs) and goes on the next launch under its own run. A run that was neither closed nor put away (a crash, a panic) also sends its log file's last 200 lines under its own id, when they hold an error.
- `logs::describe(map)` adds the game's own facts to the session (`app_version`, `locale`, `meta`). `logs::collects(category, level)` tells a costly producer whether to bother. `logs::event(category, name, data, screen)` sends an entry with a `name` and its `data`, with the message written as `name k=v …`.

## Reading them: Admin → Logs

The **Client sessions** tab of `/admin/logs` lists sessions newest-activity-first, filterable by user, lobby, platform, app version, date range, errors-only, or a text search over session and device ids. Picking a session shows its device facts, its events as tables (one for each event name, a row each, a column for each field), its recent timeline (from the in-memory ring buffer) and hands over the exact `session=` search string to paste into the host's log store for anything older; the lobbies the session was in link to the server's own record of those runs. The **Server** tab has the inverse filters: a client-session and a user filter over the live tail.

A **Flag** button on the session detail exempts it from the ordinary retention window; any session that logged an error is flagged automatically.

## Frame costs: Admin → Vitals

A client that measures its frames sends them as lines of the category
`vitals`, each a word and `key=value` numbers, on the screen they were
measured on:

- `frames n=… p50=… p95=… p99=… max=… over16=… over33=…`: a stretch of a
  screen, `n` frames, the percentiles and the longest in ms, the share of
  frames over 16.7 and 33 ms in %;
- `open settle=…`: a screen opened, the ms from the move to the frame it
  settled on.

They stay log lines, and their numbers are also summed into one row a run
and screen (`client_vitals`, `Gamend.ClientLogs.Vitals`), the percentiles
weighted by the frames each stretch drew. **Admin → Vitals**
(`/admin/vitals`) ranks devices (an install, with its platform, version and
build) by that frame-weighted p95, and screens by how long they take to
open, filtered by platform, version, build and the last day, week or month.
Other lines of the category are only lines. The rows go with their session.

## Retention

`GAMEND_CLIENT_LOGS_RETENTION_DAYS` (default 14; `0` keeps forever) deletes sessions after that many days without activity, measured from `last_seen_at`, so a long run does not start expiring the moment it began. Flagged sessions live under the longer `GAMEND_CLIENT_LOGS_RETENTION_FLAGGED_DAYS` (default 90, never shorter than the ordinary window). Events live under their own `GAMEND_CLIENT_LOGS_EVENTS_RETENTION_DAYS` (default 90), and a session is kept while it has events. Session pruning removes the *index*, not the lines: those live in the host's log store on its own retention, so an expired session loses findability here, not the ability to read lines whose id you already have.

## Reference

- **HTTP API:** [/api/docs](/api/docs) - the Client logs endpoints (policy and upload), generated from the spec.
- **Elixir API:** [`Gamend.ClientLogs`](https://docs.gamend.org/Gamend.ClientLogs.html) - ingest, session and event queries, flagging and the capture policy.
