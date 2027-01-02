---
icon: hero-heart-solid
---

# Friends & Blacklist

One table backs both features. A friendship row records a directed relationship between two users, and its status decides what that relationship means: a pending request, an accepted friendship, or a block. Blocking is therefore not a separate system: it is the same row, which is why a block cleanly supersedes whatever friendship existed before it.

## Friend lifecycle

```text
POST /friends ──► pending ──► accept ──► accepted
                     │
                     ├──► reject  ──► rejected
                     └──► block   ──► blocked

POST /users/:user_id/block ──► blocked   (no prior relationship needed)
```

A pending request is answered once. Of an accept, a reject, a block and a
cancel landing together, the first to move it out of pending stands and is the
only one anybody hears about; the others answer what it became: 409
`already_friends` for an accept of an accepted request, 403 `not_pending` for a
request already answered another way, and 404 `not_found` for one cancelled
first. `DELETE /friends/:id` cancels only a request still pending and removes
only an accepted friendship, so a block placed meanwhile is never deleted by
it. GAMEND_LIMITS_MAX_FRIENDS_PER_USER and
GAMEND_LIMITS_MAX_PENDING_FRIEND_REQUESTS are each player's, and hold however
many requests they accept or send at once.

## Turning requests off

A player who wants no friend requests turns them off: **Allow friend requests**
on the settings page's Friends tab, or from a client, `PUT /api/v1/me/preferences`
with `{"key": "friend_requests", "value": "off"}` (`on` to take them again). It is
read back from the [`preferences` row](/docs/key-value#the-accounts-preferences);
with no value there, requests are on.

While it is off, `POST /friends` to that player answers 403 `friend_requests_off`.
Requests already waiting stay and can be answered, the player can still send their
own, and a request to someone who had asked them first is still an accept.

## Blacklist

A player can block any user, whether or not a friendship exists between them. The block is symmetric in effect: it does not matter who blocked whom, the two are simply kept apart everywhere. Only the player who created a block can lift it.

| Surface | Effect of a block |
|---|---|
| Matchmaking | The matcher never puts a blocked pair in the same match. Both players keep waiting and are matched with other people instead; neither is starved, and a player blocked with everyone ahead of them does not stall the queue. |
| Lobbies | Joining a lobby that already holds a blocked player is refused with 403 blocked. This is enforced in the join transaction, so it holds for party joins and quick-join too. |
| Parties & invites | Party and group invites between blocked users are refused. |
| Chat | Direct messages between blocked users are refused. |
| Friend requests | A new request between blocked users is refused. |
| Leaderboards | The blocker reads a blocked player's row with no name and no picture: "Blocked player" on `/leaderboards`, `blocked: true` with the player's fields empty in the API. Nobody else does, the blocked player included. |

### The player window

`GamendWeb.PlayerWindow` is the window a player opens on another: who they
are, Add friend, Report and Block. `/leaderboards` opens it from a row, and a
host's own page opens it from wherever two players meet:

```heex
<.live_component
  module={GamendWeb.PlayerWindow}
  id="player-window"
  current_scope={@current_scope}
/>
```

```elixir
GamendWeb.PlayerWindow.open("player-window", user_id)
GamendWeb.PlayerWindow.open("player-window", user_id, :report)
GamendWeb.PlayerWindow.open("player-window", user_id, :block)
```

A client draws the same from the API: `GET /api/v1/users/:id` says what the
player is to the caller in `friendship` (`none`, `sent`, `friend`,
`blocked`), so its card offers what fits, and `POST /api/v1/reports` files
the report ([Reports](/docs/reports#reporting-a-player)).

Block says what it does before it is done, and the blocked player is not
told. The page hears
`{GamendWeb.PlayerWindow, id, {:befriended | :blocked | :unblocked, user_id}}`,
`id` the window's own, and draws what changed: `Gamend.Friends.blocked_ids/2` names the players of
a list the reader blocked, and `PlayerWindow.blocked_card/1` draws one.
A game that puts two players together in its own way (a shared room, a
crew) parts them in `before_friend_block/2`.

## HTTP API

Endpoints live under `/api/v1/friends`, `/api/v1/me/friends` and
`/api/v1/users/:user_id/block` - see [/api/docs](/api/docs).

One thing the spec cannot tell you: **the routes take two different kinds of
id.** Everything under `/friends/:id` (accept, reject, delete, and
`/friends/:id/block` / `/friends/:id/unblock`) takes a *friendship* id.
`/users/:user_id/block` and `/users/:user_id/unblock` take a *user* id: you block
a person, not a relationship, which is what lets you block someone you have
never interacted with.

To add someone by name, `GET /users/by_username/:username` answers the one player
with that username, in any case, and `GET /users?q=` searches: an exact username
first, then an exact display name, then the names that start with it.

A friend (`GET /me/friends`), each side of a request (`GET /me/friend_requests`,
`POST /friends`) and a found user (`GET /users`, `GET /users/:id`, `GET /users/by_username/:username`) carry the
`card` the site's player card draws beside the name: `title` (the line under
it), `title_class` (its look), `badge` (the tag after the name) and `mark`
(what is drawn on the avatar), each `""` for none, in the reader's language. They are the host's answers to
`config :gamend_web, :user_title`, `:user_title_class`, `:user_badge` and
`:user_mark`.

## Who sees an avatar and online state

| Reader | Avatar (`profile_url`) | Presence (`is_online`, `last_seen_at`) |
|---|---|---|
| A friend, or someone in the same lobby, party or group | yes | yes |
| Someone watching a public lobby | yes | yes, its members' |
| Any other signed-in player: user search, a request not yet accepted, a block, a public group's members | yes | no |
| Signed out | no, except on a public leaderboard's rows (`avatar_url`) | no |

A presence not given is sent blank, `is_online` false and `last_seen_at`
`1970-01-01T00:00:00Z`, which means "not shared", not "offline". No client can
join another player's `user:{user_id}` channel: it carries their email,
notifications and purchases. A game that wants more of it public computes a
[key-value row](/docs/key-value) and opens it in `before_kv_get/2`.

## Realtime events

Each friendship change is pushed on `user:{user_id}` to the users it involves,
as its own event. The payload is the friendship row: `id`, `requester_id`,
`target_id` and `status`.

| Event | Sent when |
|---|---|
| `incoming_request` | Someone sent you a request (to the target) |
| `outgoing_request` | You sent a request (to the requester) |
| `friend_accepted` | A request was accepted |
| `friend_rejected` | A request was rejected |
| `request_cancelled` | A pending request was withdrawn |
| `friend_removed` | A friendship was deleted |
| `friend_blocked` | A block was placed |
| `friend_unblocked` | A block was lifted |

A request, an accept and a reject also create a notification
(`notification_created`, with `metadata.type` `friend_request`,
`friend_accepted` or `friend_rejected`).

`friend_updated` is a different thing: a friend's profile and presence (online
state, name, avatar, lobby or party), as `{"friends": {user_id => profile}}`.
The whole list arrives once on join, then one entry per change.

In a block, the row stores `target_id` as the blocker and `requester_id` as the
blocked user, regardless of who sent any earlier request.

## Server scripting

```elixir
# Blacklist a player from server-side code
Gamend.Friends.block_user(user, other_user_id)
Gamend.Friends.unblock_user(user, other_user_id)

# Read the blacklist
Gamend.Friends.list_blocked_users(user_id, page: 1, page_size: 25)

# Is this pair blocked, in either direction?
Gamend.Friends.blocked?(user_a_id, user_b_id)

# Resolve a whole group at once (one query) — used by the matcher
Gamend.Friends.blocked_pairs(user_ids)
Gamend.Friends.any_blocked?(user_id, other_ids)
```

A custom matchmaking_form_matches/2 hook does not need to check blocks itself: whatever groups it returns are validated against the block list before any lobby is created, and a group pairing blocked players is dropped.

## Operations

- The Admin → Blacklist page lists every block in the system, filterable by a user on either side, with force-unblock for support cases.
- Blocks are permanent until lifted; there is no expiry. Removing a block deletes the row rather than reverting it to a friendship.
- GAMEND_LIMITS_MAX_FRIENDS_PER_USER caps accepted friendships per user; blocks are not counted against it.

## Reference

- **HTTP API:** [/api/docs](/api/docs) - every endpoint, parameter and response, generated from the spec.
- **Elixir API:** [`Gamend.Friends`](https://docs.gamend.org/Gamend.Friends.html) - the functions a plugin calls, with their
  signatures and docs.
