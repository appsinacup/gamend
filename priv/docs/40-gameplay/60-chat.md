---
icon: hero-chat-bubble-oval-left-ellipsis-solid
---

# Chat

The chat system supports messaging within lobbies, groups, parties, and between friends (direct messages). Messages can be sent, edited, deleted, and support read cursors for tracking unread counts. A word filter, a report queue and mutes ship built in, with the hook pipeline for rules of your own. Notifications are sent automatically for new messages.

## Chat types

- **lobby** — Messages sent within a lobby. Requires the sender to be a member of the lobby.
- **group** — Messages sent within a group. Requires the sender to be a member of the group.
- **party** — Messages sent within a party. Requires the sender to be in the party.
- **friend** — Direct messages between two friends. Requires an accepted friendship and neither user has blocked the other.

## API

Endpoints live under `/api/v1/chat`; the shapes are in
[/api/docs](/api/docs). Two parameters identify a conversation everywhere:

- **`chat_type`** - `lobby`, `group`, `party` or `friend`
- **`chat_ref_id`** - the lobby id, the group id, the party id, or *the other
  user's* id for a DM (not a conversation id; there is no such row)

## Read cursors and unread counts

Track which messages a user has read with read cursors. The server stores the last-read message ID per user per chat.

```text
# Mark as read: POST /api/v1/chat/read
{
  "chat_type": "lobby",
  "chat_ref_id": "01977f5a-0042-7000-8000-3f6a2d8c0a42",
  "message_id": "01977f5a-0150-7000-8000-3f6a2d8c0150"
}

# Get unread count: GET /api/v1/chat/unread
?chat_type=lobby&chat_ref_id=01977f5a-0042-7000-8000-3f6a2d8c0a42

# Response
{ "data": { "unread_count": 12 } }
```

A cursor only moves forward: marking an older message read changes nothing and answers where the cursor is. When it moves, the reader's own connections get `chat_read` (`chat_type`, `chat_ref_id`, `last_read_message_id`), so a badge cleared on one device clears on the others. Nobody else is told what a player has read.

## Architecture and message flow

The following diagram shows the flow when a chat message is sent:

```text
  Client                     Server                          Recipients
  ──────                     ──────                          ──────────

  POST /chat/messages ──►    1. Validate access
                             2. Slow mode, mute and word filter
                             3. Run before_chat_message hook
                             4. Insert into DB
                             5. Invalidate Nebulex cache
                             6. PubSub broadcast ──────────► WebSocket push
                             7. Async: after_chat_message      "chat_message_created"
                                hook + send notifications ──► "notification_created"

  PATCH /chat/messages/:id ► 1. Verify ownership (sender_id)
                                and access
                             2. Mute and word filter
                             3. Run before_chat_message hook
                                (with message_id)
                             4. Update content/metadata
                             5. Invalidate cache
                             6. PubSub broadcast ──────────► "chat_message_updated"

  DELETE /chat/messages/:id ► 1. Verify ownership
                              2. Delete from DB
                              3. Invalidate cache
                              4. PubSub broadcast ─────────► "chat_message_deleted"
                                                               (payload: {id})
```

## Real-time events

Messages are broadcast in real time via PubSub. WebSocket channels automatically forward these events to connected clients.

```text
  Chat Type   PubSub Topic              Channel
  ─────────   ────────────              ───────
  lobby       chat:lobby:{lobby_id}     LobbyChannel
  group       chat:group:{group_id}     GroupChannel
  party       chat:party:{party_id}     PartyChannel
  friend      chat:friend:{lo}:{hi}     UserChannel
              + user:{recipient_id}

  Events pushed to clients:
  ─────────────────────────
  "chat_message_created"  → Full message object (on send)
  "chat_message_updated"  → Full message object (on edit)
  "chat_message_deleted"  → { id: message_id } (on delete)
```

Friend DMs are broadcast to the sorted-pair topic and to the recipient's personal `user:{recipient_id}` topic, so the recipient receives the message on their user channel without subscribing to the friend chat topic.

Clients that cache messages locally can update in-place: on "chat_message_updated", match by message ID and replace content/metadata. On "chat_message_deleted", remove the message by ID.

## Automatic notifications

When a new chat message is sent, a notification is automatically created for each recipient except the sender. The content is empty (there is no message preview), and `metadata.type` says which chat it came from:

- **Friend DM:** Title: "New messages from friends", `metadata.type` `chat_friend`.
- **Group message:** Title: "New messages in group {group_title}", `metadata.type` `chat_group`, with `group_id`.
- **Lobby message:** Title: "New messages in your lobby", `metadata.type` `chat_lobby`, with `lobby_id`.
- **Party message:** Title: "New messages in your party", `metadata.type` `chat_party`, with `party_id`.

Notifications use upsert semantics keyed on the recipient and the title: every friend DM lands in one notification, every message in a group in one per group, and lobby and party messages in one each. A new message marks the notification unread again and increments `metadata.message_count` rather than creating a duplicate.

## Elixir context functions

The Chat context module provides functions for server-side chat operations:

```elixir
# Send a message (validates access, runs hook pipeline, broadcasts, notifies)
Gamend.Chat.send_message(%{user: user}, %{
  "chat_type" => "lobby",
  "chat_ref_id" => lobby_id,
  "content" => "Hello!",
  "metadata" => %{"color" => "blue"}
})

# List messages (paginated, cached for GAMEND_CACHE_TTL_MS, 60 s by default)
Gamend.Chat.list_messages("lobby", lobby_id, page: 1, page_size: 50)

# List friend messages (bidirectional)
Gamend.Chat.list_friend_messages(user_a_id, user_b_id, page: 1)

# Get a single message
Gamend.Chat.get_message(message_id)

# Update your own message (ownership enforced; moderated and hooked as a send)
Gamend.Chat.update_message(user_id, message_id, %{"content" => "edited"})

# Delete your own message (ownership enforced)
Gamend.Chat.delete_own_message(user_id, message_id)

# Mark messages as read (upsert cursor)
Gamend.Chat.mark_read(user_id, "lobby", lobby_id, last_message_id)

# Count unread messages
Gamend.Chat.count_unread(user_id, "lobby", lobby_id)

# Count unread friend DMs
Gamend.Chat.count_unread_friend(user_id, friend_id)

# Batch unread counts for all friends/groups
Gamend.Chat.count_unread_friends_batch(user_id, friend_ids)
Gamend.Chat.count_unread_groups_batch(user_id, group_ids)
```

## Moderation

Three primitives ship with core, all enforced server-side in
`Gamend.Chat.send_message/2` before a message is persisted: a word filter, a
report queue and mutes. An edit (`Gamend.Chat.update_message/3`) goes through
the same mute check, word filter and `before_chat_message` hook; slow mode
applies to sends only. A message core rejects never reaches the
database, PubSub or your hooks. Core ships the mechanism, not the policy. The
blocklist starts empty and nobody is muted until a moderator says so.

## Word filter

An admin-managed blocklist, edited on the admin chat filter page. Every entry
carries a severity and a match mode (`substring`, the default, or `exact` for a
whole word):

- **block** — the message is rejected and never stored; the sender is told `blocked_content`.
- **mask** — the offending token is replaced with `***` and the masked message goes through.
- **flag** — the message is stored as written, marked flagged, and a report is filed automatically.

Matching is evasion-resistant. Blocklist entries and incoming messages both go
through one shared normalizer (lower-cased, diacritics dropped, zero-width
characters removed, common leetspeak mapped (`@`→`a`, `3`→`e`, `0`→`o`, …),
repeated characters collapsed), so a word stored as `idiot` still catches
`ïd10T` and `iiiidiot`. The admin "test a phrase" box runs that same normalizer,
so what it reports is exactly what the runtime path does.

The list ships inert: nothing is enabled, and Gamend ships no profanity or
slur list of its own. `priv/chat_filter/en.txt` contains two harmless
placeholders (`badword`, `spamlink`) purely so you can try the feature; which
words are unacceptable is your game's policy, in your languages, and the server
is MIT-licensed and stays out of that decision.

### Bringing your own list

A public multi-language list you can start from:

| List | Coverage | Licence |
|---|---|---|
| [LDNOOBW](https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words) | ~30 languages, one word per line | CC-BY-4.0 |

It is the list Shutterstock started, so a `shutterstock/…` link is the same
repository, under the same licence.

Read one before you ship it, because lists built for filtering search queries are
far more aggressive than you want between players. Check the licence of
anything you vendor into your repo.

There are three ways to load one:

**From your game, by itself.** List your own folder and every list in it is
imported as `block` words at boot, for each language with no word in the
blocklist yet:

```elixir
config :gamend_core, :chat_filter_lists, [{:my_game, "priv/chat_filter"}]
```

Your `<lang>.txt` wins over core's for the same language, and its lists show
in the admin picker beside core's. A word written `=word` matches only as a
whole word (`exact`); every other one matches inside words too. A language an
admin empties comes back on the next boot, so drop a list by deleting its file
(`Gamend.Chat.Moderation.import_game_lists/0`).

**As a bundled file (needs a rebuild).** Save it as
`apps/gamend_core/priv/chat_filter/<lang>.txt`, one word per line, `#` for
comments. Rebuild, then open **Admin → Chat filter**, pick the language and a
severity, and press **Import bundled list**. The folder is read from the
compiled app's `priv/` via `Application.app_dir/2`, so a file added *after* the
build is not visible to a running server; it ships with the release like any
other asset. Anything you drop there appears in the picker automatically, and a
whole imported list can be removed again in one click (or with
`DELETE /api/v1/admin/chat/filter_words?lang=de`). Over the admin API,
`GET /api/v1/admin/chat/filter_words/languages` lists what can be imported and
`POST /api/v1/admin/chat/filter_words/import` with `{"lang": "de"}` imports it,
answering `{"data": {"imported": n}}`.

**Over the admin API (no rebuild).** Send each word to
`POST /api/v1/admin/chat/filter_words` with `{"word": "...", "severity":
"block", "lang": "de"}` (add `"match_mode": "exact"` for a whole-word match). This is the path to script when the list lives outside
your repo or changes between deploys. Tag the rows with `lang` and you keep the
same one-click bulk removal.

Either way the cap is `max_chat_filter_words`, and every word goes through the
normalizer on the way in, so one entry covers its evasive spellings.

Matching is language-agnostic: every entry is checked against every message,
because a chat line carries no reliable language signal: players code-switch,
and detecting a language from a short string is both slow and wrong. `lang` is
provenance only. It records which bundled list a row came from, powers "remove
the German list" as a bulk delete, and shows as a column in admin; it never
narrows what a message is checked against. Import the locales you actually
serve, since a benign word in one language is a slur in another, so importing
everything mostly buys false positives.

## Names

The same blocklist keeps names clean (`Gamend.Chat.Moderation.name_allowed?/1`).
A username, a display name, a group's title and description and a lobby's
title are refused when a `block` or `mask` word is in them; a name is never
shown half-masked, and `flag` words pass. A username is checked before the
`validate_username` hook, so no plugin can let one through, and the generator
skips a handle that hits. A display name a login brings (a provider's, a
device's) is dropped instead, so the login still goes through. A name is
checked as written and with `.`, `_` and `-` read as spaces, so an `exact`
word is found inside `bad_word.42`.

Names already taken before a word was listed stay until they change.
`mix gamend.names.sweep` lists every username, display name, group title or
description and lobby title the blocklist now refuses; with `--apply` a
username is replaced with a generated one and a display name is cleared,
while groups and lobbies are only listed for a moderator to rename. In a
release, `bin/<app> rpc "Gamend.Accounts.NameSweep.run()"`
(`run(apply: true)` to change them).

## Working the report queue

A report is a to-do item for a moderator, and **Admin → Chat reports** is where
you work it. A report has four states:

| Status | Meaning |
|---|---|
| `open` | Nobody has looked at it. This is what every new report starts as. |
| `reviewing` | A moderator pressed **Review** to claim it. Still in the queue — it only signals that someone has it. |
| `actioned` | Resolved, and something happened: the message was deleted, or the player was warned, muted or banned. |
| `dismissed` | Resolved, and nothing was wrong. |

Two moderators can work the queue at once: the first to close a report closes
it, and the second is told it changed.

Nothing moves a report on its own. Five actions resolve one, and each records
who did it and when:

- **Dismiss** — no action needed.
- **Ban player** — bans the account itself, for a time or for good.
- **Delete message** — removes the offending message. The report survives with
  its content snapshot, so the record of what was said is not lost.
- **Warn** — sends the player a notification and resolves the report. No mute.
- **Mute** — silences the player for a duration you choose (10 minutes to
  permanent), in one room or globally.

When a report lands, every admin gets a notification ("New chat reports").
It upserts on its title, so it stays a single unread entry whose count keeps
rising rather than one notification per report.

Each of those actions can also reply to the reporter, so someone who takes
the trouble to report abuse hears what came of it. Reports the word filter filed
itself have no reporter, so that option does not appear on them.

Warnings, mute notices and reporter replies are all prefilled with sensible
wording and are editable before sending; core supplies a starting point, not
your community's voice.

## Report queue

For a player rather than a message (cheating, griefing), see
[Reports](/docs/reports).

Players report a message with `POST /api/v1/chat/messages/:id/report` and an
optional `reason`. One report per player per message (a repeat is rejected as
`already_reported`), you cannot report your own message, and each player is
capped over a rolling 24 hours by `max_chat_reports_per_user_per_day`. Reports
the word filter files for itself on a `flag` hit have no reporter, so the
`reporter_id` is null.

Every report keeps a snapshot of the message content plus the reported user's
id, so the queue still makes sense after the message itself is deleted.
Moderators work it in the admin console, where a report moves from `open`
through `reviewing` to `actioned` or `dismissed`, with an optional resolution
note.

## Mutes

A mute silences a sender without touching their account. It is a chat ban
(`Gamend.Bans`, kind `chat`), so it lives beside IP and account bans: one list
on [/admin/bans](/admin/bans), one admin API, history kept after it ends, and
the `after_ban_created` / `after_ban_lifted` hooks. The scope decides where it
applies, and who is allowed to apply it:

- **global** — every chat type, friend DMs included. Server-authoritative: [/admin/bans](/admin/bans), the report queue, the admin API (`POST /api/v1/admin/bans` with `kind: "chat"`), or a plugin calling `Gamend.Chat.mute_user/4`. There is deliberately no public endpoint.
- **lobby**, **group**, **party** — that one room. Authority follows the room, mirroring kick: the lobby host, a group admin (or a role with `mute`, over those ranked below it), the party leader.

The scoped endpoints take `{ "target_user_id": …, "expires_at": …, "reason": … }`:

| Scope | Mute | Unmute | List active |
|---|---|---|---|
| lobby | `POST /api/v1/lobbies/mute` | `POST /api/v1/lobbies/unmute` | `GET /api/v1/lobbies/mutes` |
| group | `POST /api/v1/groups/:id/mute` | `POST /api/v1/groups/:id/unmute` | `GET /api/v1/groups/:id/mutes` |
| party | `POST /api/v1/parties/mute` | `POST /api/v1/parties/unmute` | `GET /api/v1/parties/mutes` |

Lobby and party calls take no room id; the room is the caller's own. A hostless
(matchmaking-owned) lobby has no in-game moderator, so only an admin or a plugin
can mute there.

To change a mute's duration or reason, mute the player again in the same scope:
the new mute replaces the old one, which stays in the history as lifted. The
same holds through the API. A mute placed by a lobby host, group admin or party
leader is recorded with the source `room`, one placed from the console `admin`.

When you mute someone from the console or the report queue you can notify them,
with wording prefilled from the mute (its scope, expiry and reason) or your own.
Separately, a `chat_muted` realtime event reaches the player's socket
immediately so the client can grey out its chat input.

`expires_at` sets the lifetime: a timestamp for a timed mute, omitted for a
permanent one. Expiry is evaluated when a message is sent, so a mute stops
biting the moment it lapses; a job at `expires_at` then tells the player
(`chat_unmuted`) and runs `after_ban_lifted`. Ended mutes stay as history until
retention deletes them (`GAMEND_RETENTION_BANS_DAYS`).

The muted player is pushed `chat_muted` (`scope`, `scope_ref_id`, `expires_at`,
`reason`) and `chat_unmuted` (`scope`, `scope_ref_id`) on their user channel, so
a client can grey out the input instead of discovering the mute through a
rejected send.

## Hook pipeline (moderation)

Chat messages pass through the hook pipeline before being persisted. Core's
filter and mute checks run first, so your hook never sees a message core already
blocked. Then before_chat_message is where your own rules go: custom rate
limits, per-lobby etiquette, or a call out to a classifier. It can still reject
or rewrite anything core let through. Two observation hooks watch what core did:
after_chat_message_reported fires for every report (player-filed or
filter-filed) and after_ban_created for every mute (`kind: :chat`), which is
where a strike policy belongs; see the [Server scripting](/docs/server-scripting)
guide.

```elixir
# In your hooks module (implements Gamend.Hooks behaviour)
@impl true
def before_chat_message(user, attrs) do
  content = attrs["content"] || ""

  cond do
    String.length(content) > 500 ->
      {:error, :message_too_long}

    contains_profanity?(content) ->
      {:ok, Map.put(attrs, "content", censor(content))}

    true ->
      {:ok, attrs}
  end
end

# After hook fires asynchronously (logging, analytics, etc.)
@impl true
def after_chat_message(message) do
  Logger.info("Chat message #{message.id} sent by #{message.sender_id}")
  :ok
end
```

## Caching

Message listings are cached using Nebulex with version-based invalidation. When a message is sent, edited, or deleted, the cache version for that chat is incremented, automatically invalidating stale cached results. Entries live for
`GAMEND_CACHE_TTL_MS` (60 seconds by default).

## Access rules

- **Lobby chat:** User must currently be in the lobby (user.lobby_id matches)
- **Group chat:** User must be a member of the group
- **Party chat:** User must currently be in the party (user.party_id matches)
- **Friend chat:** Users must have an accepted friendship and neither can have blocked the other
- Edit/Delete: Only the message sender can modify or delete their own messages (returns 403 otherwise)
- Messages have a maximum content length of 4096 characters (`GAMEND_LIMITS_MAX_CHAT_CONTENT`)
- Each player sends at most `GAMEND_LIMITS_MAX_CHAT_MESSAGES_PER_DAY` messages (5000) in a rolling 24 hours; past it a send answers 429 `chat_daily_limit`
- Metadata is optional and stored as a JSON map
- Slow mode: lobbies and groups have a slowdown field (seconds, 0 = off); sending again within the window returns {:error, :slowdown}
- Muted senders: a global mute silences every chat type, a scoped mute only that lobby, group or party; sending returns {:error, :muted}, and a blocked word returns {:error, :blocked_content}

## Reference

- **HTTP API:** [/api/docs](/api/docs) - every endpoint, parameter and response, generated from the spec.
- **Elixir API:** [`Gamend.Chat`](https://docs.gamend.org/Gamend.Chat.html) - the functions a plugin calls, with their
  signatures and docs.
