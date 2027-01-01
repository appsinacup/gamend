# Group quests

Goal: a quest that belongs to one group ([#104](https://github.com/appsinacup/gamend/issues/104)).
Only its members see it; progress is each member's own or one count the whole
group fills; every member is paid through the claim that exists; a group's
admin publishes from templates the host wrote. A quest with no group is
untouched.

## Why core

A plugin can fake the visible half today (`:quest_visibility_filter` plus a
`before_quest_claim` veto), but every group's quests then sit in the one cached
catalogue under the one 500-quest cap, and a shared count has nowhere to live:
a progress row is one player's. Guild and family quests are the same four
things in every game (scope, shared count, per-member claim, who may publish),
and the engine already has objectives, periods, rewards and an exactly-once
claim to build them from.

## Shape

Four columns on `quests`, one new table. Nothing else stores anything.

```
quests
  … existing …
  group_id      references groups, on_delete: delete_all   -- NULL: a global quest
  shared        boolean, default false    -- one count for the group
  template      boolean, default false    -- a definition groups publish; never runs itself
  template_key  references quests(key), on_delete: delete_all   -- the template a group's quest came from

  unique (group_id, template_key) where template_key is not null

group_quest_progress            -- a shared quest's count, one row per period
  quest_key     references quests(key), on_delete: delete_all
  period_key    string
  objective_progress  map
  status        "active" | "completed"
  completed_at  utc_datetime
  lock_version  integer
  unique (quest_key, period_key)
```

`group_quest_progress` carries no `group_id`: the quest names the group.

The changeset keeps a group's quest out of what it cannot mean, as it does for
`code_only`:

| Quest | Refused |
|---|---|
| any with `group_id` | `code_only`, `reset: "repeat"`, `prerequisite_quest_key`, `group_key` |
| `shared` | no `group_id` (unless a template), `auto_claim` |
| `template` | a `group_id`; it is never listed and no event advances it |

A group's quest has a generated key (`g-<uuid>`): `key` is unique on the whole
server and progress rows reference it, so a leader types a title, never a key.

**One name to keep apart.** `group_key`, `group_title`, `Quests.group/2` and
`?group=` already mean the collapsed entry of the quest list. The social group
is always `group_id`, in the column, the options and the API.

## Reading

The global catalogue stays global: `active_quests/0` asks for
`group_id IS NULL AND NOT template`, so the list every event and every page
starts from does not grow with the number of groups.

- `Quests.group_quests(group_id)`: that group's active quests, cached under
  `{:quests, :group, group_id, quests_version(), group_version(group_id)}`.
  A leader's change bumps only their group's version; an admin's change to a
  template bumps the global one, as any definition change does today.
- `Groups.user_group_ids/1` becomes a cached per-user read, evicted where a
  membership row is written or deleted. It is for listing and the event path.
  A claim asks the database.
- A viewer's candidates are `active_quests() ++ their groups' quests`. From
  there `user_state/2`, chains, collapsing and paging run unchanged.
- The eight queries that read `quests` directly (catalogue, admin list, count
  under the cap, stats, public completions, dashboard) take the global
  predicate in their base query. One test creates a group quest and asks every
  public endpoint for it.

## Events

`report_event/4` keeps its signature. After the global quests it advances the
quests of the player's groups:

1. `any_group_quests?/0`, one cached boolean. A server with none stops here,
   so the hot path pays one cache read.
2. The player's group ids, then each group's quests that listen to the event.
   All from cache.
3. An individual quest advances through `advance_quest/6`, the player's own
   row in `quest_progress`, exactly as a global quest does.
4. A shared quest advances the group's row (below).

A game reports nothing new: an event a member earns counts for every group
they are in.

## Shared progress

The group's row is written the way a player's row is: read, merge the
objectives, write with `lock_version`, retry on a stale write, fall back to
`Lock.serialize` when the budget runs out. It is the same code with a
different key, `(quest_key, period_key)`, so it needs no adapter-specific SQL
and inherits the floor the load test proved.

- The period is the server's clock, whatever `:quest_clock` says: a group has
  one period.
- The done marker works as it does per player: after completion an event costs
  one cache read.
- `active → completed` happens in one write, so one caller announces it:
  `quest_completed` on `group:<id>`, `after_group_quest_completed/1`, and the
  members' claim counts evicted, after the commit. Progress is announced
  through `Gamend.Coalesce.run/2`, once a second per quest.
- No row is written per member at completion. A 10,000-member group would
  insert 10,000 rows a day, most for players who never come back, and a
  completed row is never pruned.

## Claiming

`POST /me/quests/:key/claim` and `Quests.claim/3` stay the one way to be paid.

**Individual.** The existing claim, with membership in the precondition of its
`compare_and_set`: a player who left cannot claim what they finished there.

**Shared.** The member's row in `quest_progress` is written at the claim, and
writing it is the gate, as `redeem_code/2` does it:

1. The run: the oldest completed row of the quest this member has no row for
   and was a member for (`group_members.inserted_at <= completed_at`), else
   the current period's, which answers `not_completed` or `already_claimed`.
   Joining after the group finished collects nothing.
2. `before_quest_claim/3`, given the row not yet written.
3. One `INSERT … SELECT` of the member's row, `claimed`, that selects from
   their membership and the completed run: no membership or no run inserts
   nothing, and the unique index on `(user_id, quest_key, period_key)` makes a
   second claim `already_claimed`.
4. `grant_rewards/3` and the recovery sweep, unchanged.

Every member of the group at its completion may claim, whether or not their
own events counted. A game that wants otherwise vetoes in `before_quest_claim`.
A shared run waits for its members until `prune_old_periods/0` removes its
period; a `never` quest's run stays.

The list shows a shared quest with the group's counts and `claimable` when a
run waits for this member: one more query in `user_state/2`, and
`claimable_count/1` counts it from the same read.

## Publishing

The server is trusted: a plugin calls `Quests.create_quest/1` with a
`group_id` and any objectives and rewards. A player is not, and any player can
found a group, so a leader never writes an objective or a reward.

- The host ticks **Template** (and **Shared**) on a quest in `/admin/quests`.
- A group's admin publishes one: `Quests.publish(user_id, group_id,
  template_key, attrs)` copies its objectives, rewards, reset and `shared`,
  and takes the leader's `title`, `description`, `starts_at`, `ends_at` and
  `active`. Titles pass the name filter a group's title does.
- `before_group_quest_publish/3` may refuse or rewrite the attrs (a cost in
  gold, a target scaled to the member count).
- A group holds one quest per template, forever: the unique index makes a
  second publish an update. Turning it off is `active: false`; the row and its
  progress stay, so publishing again does not pay a `never` quest twice.
- `max_quests_per_group` (`Gamend.Limits`, default 20), counted and inserted
  under the group's lock.
- Changing a template rewrites its copies' objectives and rewards in the same
  transaction; deleting it deletes them.

**A template pays a player once a period, whatever the group.** A player may
be in 50 groups, or leave one for the next. A quest with a `template_key`
builds its payout key from the template, the player and the period
(`quest:t:<template_key>:<user_id>:<period_key>:<index>`) instead of the row,
so the ledger refuses the second payout. A read before the claim answers
`already_claimed` for the ordinary case; the ledger is the gate.

## API and wire

- `GET /api/v1/me/quests`: each entry gains `group_id` (`""` for a global
  quest) and `shared`; `?group_id=` lists one group's.
- New, under `/api/v1`: `GET /groups/:id/quests`, a member's view of the
  group's quests.
- New: `GET /groups/:id/quests/templates`, `PUT` and `DELETE
  /groups/:id/quests/:template_key`: an admin of the group lists what may be
  published, publishes or changes one, turns one off.
- Signed-out `GET /api/v1/quests` and a player's public completions list
  global quests only.
- On `group:<id>`, which only members join: `quests_changed`,
  `quest_progress` (shared), `quest_completed` (shared). A member's own
  `quest_progress`, `quest_completed` and `quest_claimed` stay on `user:<id>`.

Routes go in `gamend_api_routes/0`, in the `:api_auth` scope beside the group
routes: every one needs the caller.

## Web and admin

- The group's page lists its quests to members with the cards `/quests` draws;
  an admin of the group gets Publish, Edit and Turn off there.
- `/quests` shows a member their groups' quests among the rest, with the
  group's title on the card.
- `/admin/quests`: the two checkboxes, a filter for group quests, and a
  template's count of groups using it.

## What this deliberately does not do

- **No group treasury.** Rewards go to members' wallets. What the group itself
  owns (guild XP, a level) is the game's, written from
  `after_group_quest_completed/1`.
- **No objectives or rewards typed by a leader.** Templates, or the server.
- **No contribution table.** Who did how much of a shared quest is not stored;
  a game that ranks contributors already has the events and leaderboards.
- **No `repeat`, chains or collapsed entries** on a group's quest, and no
  `auto_claim` on a shared one.
- **No role system of its own.** Publishing is the group admin's
  (`Groups.can_manage_group?/2`). With group roles
  ([#103](https://github.com/appsinacup/gamend/issues/103)) it is one more
  permission in that list, `publish_quests`.
- **No notification per member** when a shared quest completes: the group
  topic tells who is online, the claim badge tells the rest.

## Alternatives considered

- **A separate table of group quest definitions.** A second changeset, admin
  form, serializer and claim path for rows that differ in one column.
- **`quest_progress.user_id` nullable, the group's row beside the players'.**
  A table rebuild on SQLite, and every per-user query learns what a NULL user
  means.
- **The group's count as the sum of its members' rows.** Nothing to keep in
  step, but every event reads every member's row to learn whether the group
  is done.
- **A counter row per objective, incremented in SQL.** No retries on a busy
  row, at the price of a second shape of progress and its own completion
  write. Worth it only if a real group outruns the optimistic write, which
  the lock fallback already backs.
- **Member rows written when the group completes.** Keeps the claim path
  untouched; see Shared progress for why not.

## Build order

1. **Scope.** `group_id`, the split caches, membership cache, the event path,
   membership in the claim, `GET /groups/:id/quests`, the group page's list.
   Server-published, individual progress.
2. **Shared.** `shared`, `group_quest_progress`, the shared advance and claim,
   the three group events, `after_group_quest_completed/1`.
3. **Publishing.** `template`, `template_key`, `Quests.publish/4`, the payout
   key, `before_group_quest_publish/3`, the leader's routes and UI.

Each step ships alone and is one migration.

## Definition of done (CONTRIBUTING)

- [ ] Migrations apply on SQLite **and** `GAMEND_DB_ADAPTER=postgres`; indexes
      on `quests.group_id`, `quests.template_key` and the two unique ones.
- [ ] A group quest is absent from the signed-out catalogue, public
      completions, stats and another group's members: one test, every endpoint.
- [ ] `Gamend.RaceCase`: many members advancing one shared row lose no
      increment and complete it once; two claims of one run pay once; a claim
      racing a kick; two publishes of one template make one row.
- [ ] The template payout key: two groups, one template, one period, one
      payout.
- [ ] `mix gamend.race.lint` clean; the publish count and insert under the
      group's lock.
- [ ] Cache rules: group list and membership follow the version-key and
      per-user read rules; covered in `Gamend.UserReadCacheTest`.
- [ ] `prune_old_periods/0` prunes `group_quest_progress`; the table is
      otherwise bounded by its quests.
- [ ] Both hooks in the six places; events in `GamendWeb.RealtimeEvents`, the
      protobuf schema and the realtime guide.
- [ ] Every response a named `GamendWeb.Schemas.*` module; `gamend.api.lint`
      and `clients/sdkgen lint` clean (Godot façade functions for the new
      operations).
- [ ] Quests and Groups guides, Data Schema guide, `CHANGELOG.md`, i18n.
- [ ] `mix precommit` green.
