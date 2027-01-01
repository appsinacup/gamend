---
icon: hero-bolt-solid
---

# WebSocket Channels

Real-time features use Phoenix PubSub to broadcast events. Domain modules publish to named topics; WebSocket channels and LiveViews subscribe to receive instant updates.

## WebSocket channels

Clients connect via WebSocket and join channels to receive real-time events. Ten channel types are available:

- **UserChannel** (`user:{user_id}`) — personal channel: friend updates/presence, notifications, KV subscriptions, user profile updates
- **LobbyChannel** (`lobby:{lobby_id}`) — per-lobby: member join/leave/kick, lobby settings, host changes
- **LobbiesChannel** (`lobbies`) — global lobby list: lobby created/updated/deleted/membership changed (excludes hidden)
- **GroupChannel** (`group:{group_id}`) — per-group: member join/leave/kick, promote/demote, join requests (to its admins) and their decisions, deleted
- **GroupsChannel** (`groups`) — global group list: group created/updated/deleted (excludes hidden)
- **PartyChannel** (`party:{party_id}`) — per-party: member join/leave, party settings, disbanded
- **TournamentChannel** (`tournament:{tournament_id}`) — one tournament, for anyone watching it: state, entry count, match results
- **LeaderboardChannel** (`leaderboard:{leaderboard_id}`) — one leaderboard, for anyone showing it: scores changed, edited, ended
- **QuestsChannel** (`quests`) — the quest catalogue changed
- **SignalingChannel** (`signaling:{lobby_id}`) — WebRTC peer-to-peer signaling relay for one lobby (see the WebRTC page)

## Payload format: JSON (default) or Protobuf

Server-to-client event payloads are JSON by default. Sockets can opt into protobuf: mapped events then arrive as binary frames encoded per the shared wire contract in proto/gamend_realtime.proto, and the official clients decode them transparently. Client-to-server pushes remain JSON in both modes.

Raw connection URL (requires the V2 channel protocol):

```text
wss://your-server/socket/websocket?vsn=2.0.0&format=protobuf&token=...
```

```javascript
const realtime = gamend.realtime({ format: 'protobuf' }) // gamend: a signed-in GamendSession
```

```gdscript
gamend_api.realtime_format = "protobuf"  # set before realtime_start()
await gamend_api.realtime_start()
```

```cpp
config.realtime_format = gamend::RealtimeFormat::Protobuf;  // before Client
gamend::Client client(std::move(config));
client.realtime().connect();
```

- Decoded protobuf payloads keep the JSON field names, with these differences: timestamps are unix-millisecond integers (last_seen_at_ms, inserted_at_ms, ...) instead of ISO 8601 strings, except `chat_muted`'s `expires_at_seconds` (unix seconds); and metadata/data values arrive already parsed.
- Gamend's registered server events have Protobuf mappings. Join and push replies stay JSON. Game plugins may register Protobuf schemas for their own events.
- The format is negotiated per connection, so JSON and protobuf clients coexist freely on the same server.

**Which to choose:** keep JSON unless you have a reason not to. It is human-readable on the wire, and because WebSocket traffic is permessage-deflate compressed the real bandwidth difference on this transport is small. Choose protobuf when you want schema-enforced payload shapes, cheaper client-side decoding, or numeric timestamps; raw payloads measure 35–84% smaller (see the encoding benchmark in protobuf_bench_test.exs), which matters mainly for clients without compression support.

### Game-defined schemas: what to implement

Free-form values (metadata, KV data, hook payloads) are JSON in the database and REST API, so on protobuf sockets they normally travel as JSON bytes. To make them compact binary, your plugin's proto file implements the following messages. Everything below is optional and independent, and anything you skip simply stays JSON. The [admin Plugins page](/admin/plugins) shows this coverage at a glance ("Protobuf schema coverage").

| You want binary… | Implement / register | Registration |
|---|---|---|
| user metadata | message UserMeta | by name, at plugin load |
| lobby metadata | message LobbyMeta | by name, at plugin load |
| group metadata | message GroupMeta | by name, at plugin load |
| party metadata | message PartyMeta | by name, at plugin load |
| a hook's request/reply | message <FnName>Request + <FnName>Reply | by name, at plugin load |
| KV data for a key | any message + kv_schemas/0 mapping | explicit: exact key or "prefix*" pattern |
| a user-channel event your plugin pushes | any message + realtime_schemas/0 mapping | explicit: event name |

KV keys are open-ended, so unlike the fixed names above there is no naming convention; the hooks module exports the mapping itself (exact keys win over prefixes, longest prefix wins). KV entry metadata always stays JSON. Overrides: metadata_schemas/0 remaps or disables the Meta conventions. Scoping: hook schemas are namespaced per plugin; metadata entities and the KV keyspace are global, so explicit registrations beat conventions, and on a conflict the first plugin in name order wins (losers are logged, and an explicit nil disables an entity for the whole deployment).

```elixir
# In the plugin's hooks module — KV data schemas are explicit
def kv_schemas do
  %{"loadout" => MyGame.V1.Loadout, "match:*" => MyGame.V1.MatchState}
end
```

```bash
# Generate all bindings from the plugin's proto/ (one schema source).
# Run from the plugin directory: relative paths resolve against it.
mix host.proto.gen proto/my_game.proto \
  --godot-out ../../godot/addons/my_game/my_game_pb.gd \
  --js-out ../../assets/js/my_game_pb.js
```

```proto
// my_game.proto - compiled into your plugin AND your client
message UserMeta { uint32 rank = 1; string clan = 2; }
```

Mirror the registration client-side:

```javascript
realtime.registerMetaSchema('user', UserMeta)
```

```gdscript
GamendProto.register_meta_schema("user", MyGamePb.UserMeta)
```

A plugin's own events (declared in `realtime_events/0` and sent with `Gamend.Realtime.push_to_user/3`) map to their messages in `realtime_schemas/0`, keyed by event name; a protobuf socket then gets that event as the message's binary, which the client decodes with the same message:

```elixir
def realtime_schemas do
  %{"quest_progress" => MyGame.V1.QuestProgress}
end
```

- Safety: if a stored metadata map does not match the registered schema (extra keys, wrong types), that push falls back to JSON, so mismatches cost bytes, never data. A plugin event whose payload has a key its message lacks goes as JSON too.
- Clients without a registered schema receive the raw bytes as metadata_pb and can decode them however they like.

## Event payload reference

Detailed payload shapes for every event pushed from the server to the client, grouped by channel.

### UserChannel `user:{user_id}`

The join's reply carries the server's clock, `{"server_now": <milliseconds since the Unix epoch>}`, so a client that joined has it with no `GET /api/v1/time`: the server's clock minus the device's is `server_now` minus the middle of the join's trip. The Balaur SDK keeps it (`client::clock_skew(socket)`, in seconds).

| Event | When | Payload |
|---|---|---|
| updated | Profile changes, on join | {id, email, profile_url, metadata, username, display_name, lobby_id, party_id, is_online, last_seen_at, linked_providers, has_password, card}; `card` is what `GET /me` sends |
| notification_created | New notification / all on join | {id, sender_id, sender_name, recipient_id, title, content, icon_url, group, metadata, read, inserted_at} |
| notifications_read | The unread count moved on any of the user's devices: notifications marked read (their ids), or unread ones deleted (no ids) | {ids, unread_count} |
| friend_updated | Friend presence/profile changes; full list on join | {friends: {"<user_id>": {user_id, friendship_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at}}} |
| kv_updated / kv_deleted | Subscribed KV entry changed (see kv:subscribe) | {key, user_id, lobby_id, data, metadata} / {key, user_id, lobby_id} |
| match_found | The user's matchmaking ticket matched into a lobby | {lobby_id, match_params} |
| ticket_queued | The user's matchmaking ticket is in the queue: joined, or put back after a failed accept | {ticket_id, match_params, queued_at_ms, requeued} |
| ticket_cancelled | The user's matchmaking ticket left the queue with no match | {ticket_id, reason} |
| wallet_updated | A currency balance changed | {currency, balance, delta} |
| inventory_updated | An item count changed | {item, quantity, delta} |
| purchase_updated | A purchase of the user's was fulfilled, revoked (a refund, a dispute) or restored, on any provider | the purchase, as `POST /api/v1/payments/validate/:provider` answers it |
| entitlement_changed | An entitlement of the user's was granted, extended, renewed or revoked: read Pro (or any unlock) again without asking | the entitlement, as `GET /api/v1/payments/entitlements` lists it (its `status`, `expires_at`) |
| result_started | A play of the user's began ([results](/docs/results)) | the result |
| result_updated | The settings (`metadata`) of a play of the user's changed while it runs | the result |
| result_event | Something happened in a play of the user's | {result_id, event} |
| result_ended | A play of the user's ended | the result |
| tournament_updated / tournament_finished | A tournament the user entered changed state | {tournament_id, slug, state} |
| tournament_match_ready / tournament_match_resolved | The user's tournament match became playable / got a verdict | {tournament_id, slug, match_id, round, deadline_at, winner_entry_id} |
| chat_message_created | Friend DM received | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_updated | Friend DM edited | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_deleted | Friend DM deleted | {id} |
| quest_progress / quest_completed / quest_claimed | A quest objective advanced / completed / rewards claimed | {id, user_id, quest_key, period_key, objective_progress, status, completed_at, claimed_at, metadata, inserted_at, updated_at} |
| chat_read | The user read a conversation up to this message, on any of their devices: clear its badge on the others | {chat_type, chat_ref_id, last_read_message_id} |
| group_invite_accepted | Someone accepted your group invite | {group_id} |
| group_invite_declined | Someone declined your group invite, or accepted it and found the group full (`reason` `full`) | {group_id, user_id, reason} |
| group_invite_cancelled | Group deleted — pending invites cancelled | {group_id, group_title} |
| group_join_request_approved | Your group join request was approved | {group_id} |
| group_join_request_rejected | Your group join request was declined | {group_id} |
| party_invite_accepted | Someone accepted your party invite | {party_id, user_id} |
| party_invite_declined | Someone declined your party invite | {party_id, user_id} |
| party_invite_cancelled | Party leader cancelled your invite | {party_id, user_id} |
| chat_muted / chat_unmuted | The user was muted / the mute was lifted | {scope, scope_ref_id, expires_at, reason} / {scope, scope_ref_id} |
| account_banned / account_unbanned | The account was banned / its ban ended | {expires_at, reason} / {} |
| ready_check_started / ready_check_updated / ready_check_passed / ready_check_failed | A matchmaking accept opened, someone answered, or it resolved | The ready check with its participants |
| incoming_request / outgoing_request / request_cancelled / friend_accepted / friend_rejected / friend_removed / friend_blocked / friend_unblocked | A friendship changed ([friends](/docs/friends)) | {id, requester_id, target_id, status} |

The `webrtc:*` events on this channel are on the [WebRTC](/docs/webrtc) page.
`friend_updated` is a friend's profile and presence, not the friendship: each
change to a friendship is its own event above, and a request, an accept and a
reject also create a `notification_created`.

### Client-to-server commands

What a client may push, and what each key holds, is `GamendWeb.RealtimeCommands` (`clients/commands.json`, which every SDK is held to). On `user:{user_id}`: `call_hook` (a plugin function, answered in the reply), `kv:subscribe`, `kv:subscribe_many` and `kv:unsubscribe` ([Key-Value Store](/docs/key-value#realtime-subscriptions)), `results:list`, `results:get` and `results:events` ([Results](/docs/results)), and `webrtc:offer`, `webrtc:ice` and `webrtc:close` ([WebRTC](/docs/webrtc)). On `lobby:{lobby_id}`: `get_server_time`, the server's clock in unix milliseconds. The `signaling:{lobby_id}` commands are on the WebRTC page.

`call_hook` is the one command that changes anything, and it takes an optional `idempotency_key` beside `plugin`, `fn` and `args`: the server runs the function once for the key, and a push sent again with the same key and arguments, after a reconnect or a timeout, gets the first reply. The same key works over HTTP and the DataChannel, with the same error codes ([Safe retries](/docs/api-conventions#safe-retries)).

A payload is checked against its row before the channel acts on it: a missing key or a value of the wrong type is answered `{"error": "validation_failed", "errors": {"<key>": ["..."]}}`, the shape a 422 has over HTTP, and the channel stays joined.

### LobbyChannel `lobby:{lobby_id}`

| Event | When | Payload |
|---|---|---|
| updated | Lobby settings changed, on join | {id, title, host_id, host_name, hostless, max_users, is_hidden, is_locked, state, state_changed_at, metadata, members (+ spectator on join)} |
| user_joined | A user joined the lobby | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| user_left | A user left the lobby | {user_id, display_name} |
| user_kicked | A user was kicked | {user_id, display_name} |
| host_changed | Lobby host changed | {new_host_id, display_name} |
| user_online | A lobby member came online | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| user_offline | A lobby member went offline | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| user_updated | A lobby member was updated | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| chat_message_created | New lobby chat message | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_updated | Lobby chat message edited | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_deleted | Lobby chat message deleted | {id} |
| state_changed | The lobby moved to another lifecycle state | {lobby_id, from, to, state_changed_at} |
| result_started, result_updated, result_event, result_ended | A play its members may read, as on `user:<id>` | as on `user:<id>` |
| ready_check_started / ready_check_updated / ready_check_passed / ready_check_failed | A ready check opened, someone answered, or it resolved | The ready check with its participants |

### LobbiesChannel `lobbies`

| Event | When | Payload |
|---|---|---|
| lobby_created | New lobby created, or a hidden one made visible (excludes hidden) | {id, title, host_id, host_name, hostless, max_users, is_hidden, is_locked, state, state_changed_at, metadata, is_passworded} |
| lobby_updated | Lobby settings or state changed (excludes hidden) | {id, title, host_id, host_name, hostless, max_users, is_hidden, is_locked, state, state_changed_at, metadata, is_passworded} |
| lobby_deleted | Lobby deleted, or made hidden (excludes lobbies hidden throughout) | {id} |
| lobby_membership_changed | Member count changed (excludes hidden) | {id} |

### GroupChannel `group:{group_id}`

| Event | When | Payload |
|---|---|---|
| updated | Group settings changed, on join | {id, title, slug, description, icon_url, type, max_members, creator_id, creator_name, metadata} |
| member_joined | New member joined | {group_id, user_id, display_name} |
| member_left | Member left | {group_id, user_id, display_name} |
| member_kicked | Member kicked | {group_id, user_id, display_name} |
| member_promoted | Member promoted to admin | {group_id, user_id, display_name} |
| member_demoted | An admin lost that role | {group_id, user_id, display_name} |
| member_role_changed | A member was given another role, a promotion or demotion included | {group_id, user_id, display_name, role} |
| member_online | A group member came online | {user_id, is_online: true} |
| member_offline | A group member went offline | {user_id, is_online: false} |
| join_request_created | Someone asked to join; sent only to those who may answer (`approve_requests`) | {group_id, user_id, display_name} |
| join_request_cancelled | Someone took their request back; sent only to those who may answer (`approve_requests`) | {group_id, user_id, display_name} |
| join_request_approved | Join request approved | {group_id, user_id, display_name} |
| join_request_rejected | Join request rejected | {group_id, user_id, display_name} |
| member_updated | A group member was updated | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| chat_message_created | New group chat message | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_updated | Group chat message edited | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_deleted | Group chat message deleted | {id} |
| deleted | The group was deleted; the channel closes | {id} |

### GroupsChannel `groups`

| Event | When | Payload |
|---|---|---|
| group_created | New group created, or a hidden one made visible (excludes hidden) | {id, title, slug, description, icon_url, type, max_members, creator_id, creator_name, metadata} |
| group_updated | Group settings changed (excludes hidden) | {id, title, slug, description, icon_url, type, max_members, creator_id, creator_name, metadata} |
| group_deleted | Group deleted, or made hidden (excludes groups hidden throughout) | {id} |

### PartyChannel `party:{party_id}`

| Event | When | Payload |
|---|---|---|
| updated | Party settings changed, on join | {id, leader_id, leader_name, max_size, metadata, members} |
| member_joined | User joined the party | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| member_left | User left the party | {user_id, display_name} |
| disbanded | Party was disbanded | {party_id} |
| ready_check_started / ready_check_updated / ready_check_passed / ready_check_failed | A ready check opened, someone answered, or it resolved | The ready check with its participants |
| member_online | A party member came online | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| member_offline | A party member went offline | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| member_updated | A party member was updated | {user_id, id, username, display_name, profile_url, metadata, is_online, is_activated, last_seen_at} |
| chat_message_created | New party chat message | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_updated | Party chat message edited | {id, content, metadata, sender_id, sender_name, chat_type, chat_ref_id, inserted_at} |
| chat_message_deleted | Party chat message deleted | {id} |

### TournamentChannel `tournament:{tournament_id}`

For a tournament page or a bracket, entered or not. What an entrant is told about their own tournaments arrives on their user channel without it.

| Event | When | Payload |
|---|---|---|
| updated | Its state, settings (a title, a start time: read it again) or entry count moved, at most once a second | {tournament_id, slug, state, entry_count} |
| match_resolved | A match got its result | {tournament_id, slug, match_id, round, deadline_at, winner_entry_id} |
| deleted | The tournament was deleted; the channel closes | {tournament_id, slug, state} |

### LeaderboardChannel `leaderboard:{leaderboard_id}`

The events say what to read again and carry no scores: which page, key or place a client shows is its own to ask for.

| Event | When | Payload |
|---|---|---|
| records_changed | Scores were written or removed, at most once a second | {leaderboard_id, slug} |
| updated | The board was edited, or ended | {leaderboard_id, slug} |
| deleted | The board was deleted; the channel closes | {leaderboard_id, slug} |

### QuestsChannel `quests`

| Event | When | Payload |
|---|---|---|
| quests_changed | A quest was added, edited or removed, at most once a second: read the list again | {} |

### Watching a tournament or a board

`tournament:` and `leaderboard:` take an id, never a slug (a slug names another season's board or tournament later), and refuse one that names nothing with `not_found`. All three are behind their pages' feature flag: `listing_disabled` when it is off. "At most once a second" is per app instance.

```javascript
const board = realtime.joinLeaderboardChannel(leaderboardId)
board.on('records_changed', () => reloadTopTen())
```

```gdscript
gamend_api.leaderboard_records_changed.connect(func(_board): reload_top_ten())
gamend_api.listen_to_leaderboard(leaderboard_id)
```

```cpp
client.realtime().join_leaderboard(leaderboard_id);
```

## How it works

```text
  Domain module (e.g. Lobbies)
       │
       ├── performs DB operation
       │
       └── Phoenix.PubSub.broadcast("lobby:42", {:lobby_user_joined, user})
                │
                ▼
         ┌──────────────────┐
         │  Phoenix PubSub  │  (in-memory, distributed in cluster)
         └──────┬───────────┘
                │
           ┌────┴────┐
           ▼         ▼
      LobbyChannel   Admin LiveView
      (sends JSON    (updates UI
       to client)     via stream)
```

## Delivery details

- All broadcasts are fire-and-forget; subscribers don't acknowledge receipt
- In a cluster, PubSub automatically distributes messages across nodes (`Phoenix.PubSub.PG2`, over Erlang's `:pg`)
- WebSocket connections are authenticated on socket connect, not on channel join: the socket needs a valid JWT access token (a refresh token is refused), and a connection without one is rejected before any channel can be joined
- A socket that sends nothing for `GAMEND_REALTIME_SOCKET_TIMEOUT_MS` (default 5 minutes) is closed. The default is long because browsers pause a background tab's game loop, heartbeats included; a hard disconnect still ends the socket at once. A single frame larger than `GAMEND_REALTIME_SOCKET_MAX_FRAME_BYTES` (default 128 KB) is refused
- An account may hold `GAMEND_LIMITS_MAX_SOCKETS_PER_USER` sockets (default 20) on one app instance; the next is refused with a 403. [One connection per account](#one-connection-per-account) says how to let it in instead
- Friend DMs are broadcast to both the sorted-pair topic and each user's personal topic, so the recipient receives the message even without subscribing to the friend chat topic directly.
- Clients that cache messages locally can update in place: `chat_message_updated`
  carries the full message, and `chat_message_deleted` carries only its `id`.

## One connection per account

To have a new connection take the place of the old one, so the last one wins:

```bash
GAMEND_LIMITS_MAX_SOCKETS_PER_USER=1
GAMEND_REALTIME_SOCKET_LIMIT_POLICY=replace
```

At the limit, `replace` lets the new socket in and closes the account's oldest one; with a higher limit the newest that many stay. It counts the account's sockets across the cluster, where `reject` (the default) counts them per app instance. It covers game sockets (`/socket`), not the website's pages, and signs nobody out: the replaced client keeps its tokens and the REST API.

The replaced socket is closed with code `4001` and reason `connection_replaced`. **A client must not reconnect on its own after that code**: it would take the place back, the other would do the same, and the two would replace each other without end. The SDKs stop and say so, for the game to show "signed in on another device" and offer to connect here again:

| SDK | How it says it | Taking the place back |
|---|---|---|
| JavaScript | `realtime.onReplaced(callback)` | `realtime.socket.connect()` |
| Godot | `socket_replaced` on `GamendApi`; `network_failed("replaced", …)` from the watchdog | `realtime_start()`, `retry_network()` |
| C++, C#, Rust, Unity, Unreal | the realtime state `Replaced` | `connect()` |
| Balaur | `closed` with `reason` `connection_replaced` | `client::connect(node)` |

An SDK from before this setting reconnects after any close, so ship the updated game before turning `replace` on.

## Chat notifications

When a new chat message is sent, a notification is automatically created for recipients:

- **Friend DM:** One notification per recipient for all friend DMs: "New messages from friends" (`metadata.type` `chat_friend`).
- **Group message:** One notification per group: "New messages in group {group_name}" (`chat_group`, with `group_id`). Sent to all group members except sender.
- **Lobby message:** "New messages in your lobby" (`chat_lobby`, with `lobby_id`). Sent to all lobby members except sender.
- **Party message:** "New messages in your party" (`chat_party`, with `party_id`). Sent to all party members except sender.

Notifications use upsert semantics, keyed on the title: a new message marks the existing notification unread and adds 1 to `metadata.message_count` rather than creating a duplicate.

## Quest completion notifications

When a user completes a quest, a notification is automatically created:

- **Title:** "Quest completed: {quest_title}" ("Achievement unlocked: {quest_title}" for quests categorised `achievement`)
- **Metadata:** `{type: "quest_completed", quest_key, category, quest_title}`

Progress increments do not generate notifications; only completion does. The notification is a self-notification (sender = recipient) since it is system-generated.
