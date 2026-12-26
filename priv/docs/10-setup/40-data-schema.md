---
icon: hero-circle-stack-solid
---

# Data Schema

The tables a game reads, writes or joins against, and what their columns mean.
Two companions to this page:

- [**Admin runtime**](/admin/runtime) - a live ER diagram of every table,
  generated from the running schema.
- [**Elixir API**](https://docs.gamend.org/api-reference.html) - each
  schema module with its `t:t/0` type and changesets.

The field lists below are curated: they cover the columns you will actually
touch and the invariants that are not visible from a type.

## Conventions

These hold everywhere, so the tables below list only what is specific to them:

- **Ids** are UUIDv7 strings — time-ordered, so they sort chronologically.
  A schema that `use Gamend.Schema` types its id and foreign keys as
  `Ecto.UUID`; the id column is `NOT NULL` on SQLite as on Postgres.
- **Timestamps** are always UTC. Every table has `inserted_at`, except
  `results` and `result_events` (`started_at` and `elapsed_ms` say when);
  append-only tables (`ledger_entries`, `inventory_ledger`, `users_tokens`,
  `user_activity_days`, `tournament_brackets`, `client_events`,
  `client_session_lobbies`, `analytics_events`, `sent_messages`,
  `notification_digest_items`) have no `updated_at`.
- **`metadata`** is a free-form JSON map you own. Core never interprets it.
- **Foreign keys** cascade on delete unless noted, so removing a user removes
  their rows.

## users

[`Gamend.Accounts.User`](https://docs.gamend.org/Gamend.Accounts.User.html)

| Column | Type | Notes |
|---|---|---|
| `email` | string | Unique; null for provider-only accounts |
| `hashed_password` | string | Argon2id (old bcrypt hashes still verify); null for OAuth-only accounts |
| `username` | string | Unique lowercase handle, chosen at registration or generated |
| `display_name` | string | Human-friendly, not unique |
| `profile_url` | string | Avatar URL. May hold a provider's URL until it is mirrored; only one under `avatars/<id>/`, or one of the site's icons (`/icons/<name>.svg`), is ever sent (`User.public_avatar_url/1`) |
| `discord_id` `google_id` `facebook_id` `github_id` `steam_id` `apple_id` `device_id` | string | Linked identities, all nullable |
| `is_admin` | boolean | Grants `/admin` and the admin API |
| `is_activated` | boolean | `false` blocks login without deleting the account |
| `is_online` | boolean | Presence; cleared on disconnect |
| `last_seen_at` | utc_datetime | Last contact; a connected socket keeps refreshing it |
| `token_version` | integer | Bump to revoke every JWT the user holds |
| `lobby_id` | FK lobbies | Current lobby, nullable. **Not** cleared on disconnect |
| `party_id` | FK parties | Current party, nullable |
| `lobby_joined_at` `party_joined_at` | utc_datetime_usec | When the lobby or party seat was taken, written with `lobby_id` / `party_id`; orders host and leader handover |
| `confirmed_at` | utc_datetime | Email confirmation |
| `deletion_scheduled_at` | utc_datetime | When an account its owner deleted goes, under `GAMEND_AUTH_DELETION_GRACE_DAYS`; null otherwise |
| `preferences` | map | Notification choices per group and channel (`Gamend.Notifications.Preferences`), the theme, `friend_requests` (`on`/`off`), the time zone. Private: never sent to other players, and not `metadata` |
| `metadata` | map | Yours |

## lobbies

[`Gamend.Lobbies.Lobby`](https://docs.gamend.org/Gamend.Lobbies.Lobby.html)

| Column | Type | Notes |
|---|---|---|
| `title` | string | Display title; two lobbies may share one |
| `host_id` | FK users | Null for hostless (matchmaking-owned) lobbies |
| `hostless` | boolean | Server owns it; no player may edit it |
| `max_users` | integer | Default 8 |
| `is_hidden` | boolean | Excluded from public listings |
| `is_locked` | boolean | Blocks joins; server code may pass `bypass_lock` |
| `password_hash` | string | Argon2id (old bcrypt hashes still verify); optional join password |
| `state` | string | Lifecycle word. Core sets `created`; the game owns the vocabulary (enforced in `before_lobby_state_change`) |
| `state_changed_at` | utc_datetime | When `state` last changed |
| `slowdown` | integer | Chat slow-mode seconds, 0 = off |
| `webrtc_enabled` | boolean | Doubles as the WebRTC signaling room switch. Default `false` |
| `webrtc_topology` | string | `star` or `mesh`; nullable |
| `webrtc_late_join` | boolean | Whether a non-member may connect to the room. Default `true` |
| `webrtc_reconnect_timeout_ms` | integer | Grace period before a dropped peer is announced gone. Default 30 000 |
| `webrtc_host_id` | FK users | Pinned star host; nullable. Also lets that user manage the lobby |
| `metadata` | map | Searchable in lobby listings |

Membership lives on `users.lobby_id`, not a join table, so a user is in at most
one lobby, and disconnecting does not clear it. `state` is server-owned: the
host may set it on a host-managed lobby via `POST /lobbies/state`, hostless
lobbies are server-only, and a plain lobby update can never write it. Core
validates only that the word is 1-64 bytes and enforces no ordering, so a game
that wants a closed vocabulary rejects the move in `before_lobby_state_change`.

The `webrtc_*` columns are the WebRTC signaling room: a room *is* a lobby, with
no separate record. Like `state` they are server-owned: only
`Gamend.Signaling.configure/2` writes them. The star host is
`webrtc_host_id` when set, otherwise `host_id`. See the [WebRTC](/docs/webrtc) guide.

## parties

| Column | Type | Notes |
|---|---|---|
| `leader_id` | FK users | Creator; invites are leader-only |
| `max_size` | integer | Default 4 |

Membership is `users.party_id`. Invites live in `party_invites`
(`party_id`, `sender_id`, `recipient_id`, `status`), independent of
notifications, so deleting the notification does not cancel the invite.

## friendships

[`Gamend.Friends.Friendship`](https://docs.gamend.org/Gamend.Friends.Friendship.html)

| Column | Type | Notes |
|---|---|---|
| `requester_id` | FK users | Who asked; **the blocked user** when status is `blocked` |
| `target_id` | FK users | Who was asked; **the blocker** when status is `blocked` |
| `status` | string | `pending` / `accepted` / `rejected` / `blocked` |

Unique on `(requester_id, target_id)`. One table carries both friendships and
the blacklist: a block is always stored in the canonical direction regardless
of who sent the original request, so at most one row exists per pair and a
block reliably supersedes an existing friendship. Blocks are read in both
directions and enforced in matchmaking, lobby joins, party and group invites,
chat and friend requests.

## groups

| Column | Type | Notes |
|---|---|---|
| `title` | string | Display name; two groups may share one (plain index). The slug is what names a group |
| `slug` | string | Its name in a URL, unique per creator (`creator_id, slug`): `<owner>/<slug>` |
| `icon_url` | string | Its icon: an uploaded image, or one of the site's icons, `/icons/<name>.svg` (`Gamend.Icons`; a random one when none is given) |
| `type` | string | `public` / `private` / `hidden`, default `public` |
| `max_members` | integer | Default 100 |
| `creator_id` | FK users | Owner |
| `slowdown` | integer | Chat slow-mode seconds |

Membership is `group_members`; `group_invites` and `group_join_requests` carry
the two directions of joining, each with a `status`.

## kv_entries

| Column | Type | Notes |
|---|---|---|
| `key` | string | Free-form; unique within its scope (global, a user's, a lobby's, or a user's in a lobby) |
| `user_id` | FK users | Set for user-scoped keys |
| `lobby_id` | FK lobbies | Set for lobby-scoped keys; deleted with the lobby |
| `value` | map | The stored JSON |

Global entries leave both ids null. Clients never write KV: they can only read
(`GET /api/v1/kv/:key`, gated by the `before_kv_get` hook). Every write comes
from server code or the admin API.

## quests

One table drives achievements, dailies, seasonal events and quest lines. What
separates them is `reset` (how often progress restarts) and `category` (how you
group them for display). An achievement is a quest that never resets. There is
no separate achievements table.

| Column | Type | Notes |
|---|---|---|
| `key` | string | Unique slug, e.g. `daily_win_3` |
| `title` `description` `icon_url` | string | Display |
| `reset` | string | `never` / `daily` / `weekly` / `monthly` / `interval` / `repeat` (re-arms as soon as it is claimed) |
| `reset_interval_days` | integer | With `reset: "interval"`; 14 = biweekly |
| `category` | string | Free-form grouping, e.g. `achievement` |
| `group_key` | string | Quests sharing it list as one entry; indexed, nullable |
| `group_title` | string | Names that collapsed entry; nullable |
| `objectives` | jsonb | List of `{event, target, params}` |
| `rewards` | jsonb | List of `{type, code, amount}` |
| `auto_claim` | boolean | Grant on completion instead of requiring a claim |
| `prerequisite_quest_key` | string | Chains; nullable |
| `starts_at` / `ends_at` | utc_datetime | Event window; nullable |
| `hidden` | boolean | Listed but obscured until completed |
| `sort_order` | integer | Display order |
| `active` | boolean | Soft disable |
| `code_only` | boolean | Only a redemption code finishes it |

## quest_codes

Redemption codes of a `code_only` quest. Bounded by what admins generate, and they go with their quest.

| Column | Type | Notes |
|---|---|---|
| `quest_key` | string | FK to `quests.key` |
| `token` | text | The code as people see it |
| `lookup` | text | Normalized token; unique across quests |
| `max_uses` | integer | `1` single-use, `N` the first N players, null every player once |
| `uses` | integer | How many players redeemed it |
| `status` | string | `active` / `revoked` |
| `metadata` | jsonb | Copied onto each player's progress row |

## quest_progress

| Column | Type | Notes |
|---|---|---|
| `user_id` | FK users | |
| `quest_key` | string | FK to `quests.key` |
| `period_key` | string | Reset bucket: `static`, `2026-07-22`, `2026-W30` |
| `objective_progress` | jsonb | Objective index to count |
| `status` | string | `active` / `completed` / `claimed` |
| `completed_at` | utc_datetime | Null until every objective is met |
| `claimed_at` | utc_datetime | Null until rewards are claimed |
| `rewards_granted_at` | utc_datetime | Null until every reward applied |
| `code_id` | FK quest_codes | The redemption code that finished it; nullable |

Unique on `(user_id, quest_key, period_key)`. A new period is simply a new row
on the next reported event; nothing fires at midnight, and period boundaries
follow the server's clock (`GAMEND_CLOCK_TIME_ZONE`, UTC by default) unless the
host sets `:quest_clock` to `:player`.

## leaderboards and leaderboard_records

[`Gamend.Leaderboards.Leaderboard`](https://docs.gamend.org/Gamend.Leaderboards.Leaderboard.html)

| leaderboards | Type | Notes |
|---|---|---|
| `slug` | string | Unique identifier |
| `sort_order` | enum | `asc` / `desc`, default `desc` |
| `operator` | enum | `set` / `best` / `incr` / `decr`, default `best` |
| `starts_at` / `ends_at` | utc_datetime | Optional window; null `ends_at` = open |
| `user_metadata_keys` | string[] | Paths into `users.metadata` each row carries (`player.pass_level`); `[]` for none. JSON on SQLite |
| `hidden` | boolean | Left out of every public listing; still read by id or slug. Default `false` |

| leaderboard_records | Type | Notes |
|---|---|---|
| `leaderboard_id` | FK leaderboards | |
| `user_id` | FK users | Nullable — a record may belong to a label instead |
| `label` | string | Team or arbitrary entrant name |
| `key` | string | Splits the board into separate rankings, each ranked on its own; `""` by default. Unique with `(leaderboard_id, user_id)` or `(leaderboard_id, label)` |
| `score` | integer | Combined per the board's `operator` |
| `rank` | integer | Virtual, not stored: computed when records are read |

## chat_messages and chat_read_cursors

| chat_messages | Type | Notes |
|---|---|---|
| `sender_id` | FK users | |
| `content` | string | 1-4096 chars |
| `chat_type` | string | `lobby` / `group` / `party` / `friend` |
| `chat_ref_id` | uuid | Lobby id, group id, party id, or the other user's id |

| chat_read_cursors | Type | Notes |
|---|---|---|
| `user_id` | FK users | |
| `chat_type` / `chat_ref_id` | | Which conversation |
| `last_read_message_id` | FK chat_messages | Drives unread counts |

Access is checked per type: lobby, group and party messages require membership, direct
messages require an accepted friendship and no block either way.

## chat_filter_words

[`Gamend.Chat.FilterWord`](https://docs.gamend.org/Gamend.Chat.FilterWord.html)

| Column | Type | Notes |
|---|---|---|
| `word` | string | Unique. Stored **normalized** — lower-cased, diacritics and zero-width characters dropped, leetspeak folded, repeats collapsed. A matching key, not display text |
| `severity` | string | `block` rejects the message, `mask` replaces the hit with `***`, `flag` stores it and files a report. Default `block` |
| `match_mode` | string | `substring` matches anywhere, `exact` only a whole word. Default `substring` |
| `lang` | string | Which bundled list the row was imported from; null for hand-added. Provenance only |

The table ships empty; the admin filter page fills it, from a bundled list or by
hand. Matching is language-agnostic: every row is checked against every
message, so `lang` never narrows what a message is tested against. It exists to
make "remove the German list" one bulk delete.

## chat_reports

[`Gamend.Chat.Report`](https://docs.gamend.org/Gamend.Chat.Report.html)

| Column | Type | Notes |
|---|---|---|
| `reporter_id` | FK users | Who reported. **Null when the word filter filed the report itself.** Nulled, not deleted, if the user goes |
| `message_id` | FK chat_messages | Nulled if the message is deleted — the report outlives it |
| `reported_user_id` | FK users | The message's sender, denormalized |
| `content_snapshot` | text | The message as sent, so the queue still reads after deletion |
| `reason` | string | The reporter's words; `Filter: <words>` on a filter-filed report |
| `status` | string | `open` / `reviewing` / `actioned` / `dismissed`, default `open` |
| `resolved_by` | FK users | The moderator; nulled if that account goes |
| `resolution_note` | text | Why it was closed that way |
| `resolved_at` | utc_datetime | Null until resolved |

Unique on `(reporter_id, message_id)` so a player cannot report one message
twice. It is partial, so the many filter-filed rows (null reporter) never collide
with each other.

## bans

[`Gamend.Bans.Ban`](https://docs.gamend.org/Gamend.Bans.Ban.html)

| Column | Type | Notes |
|---|---|---|
| `kind` | string | `ip`, `account` or `chat` (a mute) |
| `subject` | string | The IP (an IPv6 one as its /64), or the user id |
| `user_id` | FK users | The banned or muted player; null for an IP ban. Deleting the account deletes its bans |
| `scope` | string | A chat ban's reach: `global` / `lobby` / `group` / `party`; null for the other kinds. A global mute covers friend DMs too |
| `scope_ref_id` | uuid | A scoped mute's lobby, group or party; not a foreign key, since it points at three tables |
| `expires_at` | utc_datetime | When the ban ends; null is permanent |
| `reason` | text | Why, as the banned player is shown it |
| `source` | string | `admin`, `api`, `room` (a room's own authority), `plugin` or `system` |
| `banned_by` / `lifted_by` | FK users | Who placed and who lifted it; nulled if that account goes |
| `lifted_at` | utc_datetime | Set when lifted or replaced; null while in force or once expired |

A target (kind, subject and, for a mute, its reach) has at most one active ban:
placing another lifts the old one. Rows stay after a ban ends, as history, until
retention deletes them (`bans_days`). Expiry is read against `expires_at`, never
swept.

## notifications

| Column | Type | Notes |
|---|---|---|
| `sender_id` / `recipient_id` | FK users | |
| `title` `content` | string | |
| `read` | boolean | |
| `metadata.type` | string | Routes client handling, e.g. `quest_completed` |

`quest_completed` carries `{ quest_key, category, quest_title }`. Plugins
declare their own types via `notification_types/0`; undeclared types are
rejected at write time.

## sent_messages

One row per email or push that went out (`Gamend.Sent`), for the admin's Sent card.

| Column | Type | Notes |
|---|---|---|
| `channel` | string | `email` or `push` |
| `kind` | string | `Gamend.Sent.SentKind`: `login_link`, `notification`, `digest`, `test`, ... |
| `group_key` | string | The notification group, if any |
| `batch_id` | uuid | The announcement it was part of |
| `user_id` | FK users | Deleted with the user; empty for a bare address (a test email) |
| `address` | string | The email address, or the device (`ios · apns`) |
| `subject` | string | Subject or push title |
| `body` | map | What it said, sign-in links, codes and unsubscribe links hidden |
| `status` / `reason` | string | `sent`, `failed`, `invalid` (dead device), and why |

Pruned after `sent_messages_days` (30).

## wallets and inventory

| wallets | Type | Notes |
|---|---|---|
| `user_id` | FK users | Unique with `currency` |
| `currency` | string | e.g. `coins` |
| `balance` | integer | Never written directly; changed through the ledger |

| inventory_items | Type | Notes |
|---|---|---|
| `user_id` | FK users | Unique with `item` |
| `item` | string | Item code |
| `quantity` | integer | |

Every balance change appends to `ledger_entries` (and `inventory_ledger` for
items) with an `idempotency_key`, so a retried grant cannot pay out twice. The
ledger is the audit trail; the balance is a cache of it.

## Everything else

| Table | Holds | Guide |
|---|---|---|
| `users_tokens` | Session, magic-link and email-change tokens, pruned on their own expiry | Authentication |
| `oauth_sessions` | In-flight OAuth handshakes, pruned once a day old | Authentication |
| `login_lockouts` | Failed passwords per email address (a SHA-256 of it, never the address) and the lock they set, pruned once both run out | Authentication |
| `bans` | IP address, account and chat bans (mutes): end, reason, who placed and lifted them; kept as history after they end, pruned by retention | Security |
| `matchmaking_tickets` | Queue state, one per player (a party's tickets share its id); the lobby a host's ticket fills (`lobby_id`); when it was seated (`seated_at`), which outlasts the match's lobby | Matchmaking |
| `ready_checks`, `ready_check_participants` | "Everyone must answer" boards on a lobby or party, one row per participant; where an accepted match will sit (`seating`, never sent to clients) | Matchmaking |
| `tournaments`, `tournament_entries`, `tournament_matches`, `tournament_brackets` | Bracket state per occurrence | Tournaments |
| `results`, `result_events` | One play per player and what happened in it, in order | [Results](/docs/results) |
| `purchases`, `entitlements`, `store_products`, `provider_products`, `provider_events`, `reconciliation_cursors` | Store catalogue, receipts and provider webhooks | Payments |
| `payment_charges` | Each time money moved for a purchase (sale, renewal, refund): what revenue is read from | Payments |
| `push_tokens` | Device tokens for push, pruned when stale | Push notifications |
| `notification_digest_items` | Notices waiting for a user's next digest email; a row goes when its digest is sent | Notifications |
| `client_sessions` | One row per run of the game on a device, the index of its log lines | [Client logs](/docs/client-logs) |
| `client_events` | A client log entry that names an event (`name`, `data`), one row each, pruned after `GAMEND_CLIENT_LOGS_EVENTS_RETENTION_DAYS` | [Client logs](/docs/client-logs) |
| `client_vitals` | Frame and screen-open timings from a client's `vitals` lines, one row per run and screen, pruned with its session (Admin → Vitals) | [Client logs](/docs/client-logs) |
| `idempotency_keys` | One row per idempotency key a client sent with a write: a hash of the caller, endpoint and key (never the key), a hash of the request, and the answer to replay; pruned after `GAMEND_RETENTION_IDEMPOTENCY_KEYS_HOURS` | [API conventions](/docs/api-conventions#safe-retries) |
| `user_activity_days` | One row per user per UTC day seen; source of DAU and D1/D7/D30 | Player analytics |
| `analytics_daily_counts` | One row per `(day, key)` game-defined counter, incremented in place | Player analytics |

Anything that grows without bound has a retention window; see the
`GAMEND_RETENTION_*` variables in the [Data retention](/docs/data-retention) guide.
