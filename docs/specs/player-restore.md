<!-- api-lint: unimplemented -->

# Player restore — one account back to an earlier point

Design spec. Builds on `Gamend.Accounts.GuestMerge` (shipped), the wallet and
inventory ledgers (shipped) and `Gamend.Export.Convert` (shipped). Asked for in
issue #123.

Goal: put **one player's progress** back to how it was at an earlier time, with
every other player untouched and the server running.

## Why core

A bad deploy, a bug or a wrong admin edit damages an account. Today the
operator's choices are a whole-server restore, which loses what everyone else
did since, or fixing fields by hand in the admin console.

The pieces are in core already, and only core can join them:

- `GuestMerge` walks every area a player owns (KV, wallets, inventory,
  leaderboards, quests, metadata, preferences) with one rule per area, and asks
  the host about its own data through `merge_user_data/2`. A restore is the same
  walk with another rule and another source.
- The ledgers keep the balance after every change (`balance_after`,
  `quantity_after`) and are never pruned by default
  (`GAMEND_RETENTION_LEDGER_DAYS=0`). A wallet's balance at any past time is in
  the live database.
- `Convert` reads another Gamend database through a second repo, by schema, on
  both adapters.
- Every id is a UUID (`Gamend.Schema`), so a row read from a backup keeps its
  id.

## Where the earlier state comes from

Two sources. The first needs no backup.

| Source | Gives | Limit |
|---|---|---|
| The ledgers, in the live database | wallet balances and item quantities at any time | as far back as `GAMEND_RETENTION_LEDGER_DAYS` keeps entries |
| A backup, opened read-only as a second repo | KV, quest progress, leaderboard records, item metadata, `users.metadata`, `users.preferences` | only the moments a backup was taken |

A backup is any Gamend database this release can read:

- **Postgres, self-hosted**: a dump restored beside the live database, which
  `docker/backup/restore.sh <dump> --into <name>` does today.
- **SQLite, self-hosted**: the `gamend.db` file `Gamend.Release.export/2`
  writes.
- **Gamend Cloud**: one of the server's hourly points (`Backups.points/1`),
  restored to a scratch database instead of over the live one.

The backup is migrated up to this release before it is read, and refused when
it is ahead of it: the check `Convert` already makes (`same_migrations/1`).

## What is restored, and how

| Area | Rule |
|---|---|
| Wallets | Each currency's balance is set to the point's by **one new ledger entry**, reason `restore`. No entry is deleted or edited. |
| Inventory | Each item's quantity the same way, through the inventory ledger. Item metadata is replaced from the backup. |
| KV | The player's own keys (`user_id` set, no lobby) become the backup's: changed keys overwritten, keys the backup lacks deleted. Through `Gamend.KV`, so caches and subscribers follow. |
| Quests | The player's `quest_progress` rows become the backup's, for quests that still exist. Restored rows take new ids (see the reward keys below). |
| Leaderboards | The player's own records become the backup's, on boards that still exist. Ranks are computed on read, so no other row changes. |
| Profile data | `users.metadata` and `users.preferences` are replaced. |
| The game's own data | A new hook, `restore_user_data(user, point, source)`, called first, as `merge_user_data/2` is. |

With no backup given, only wallets and item quantities are restored.

### Never touched

- **Identity and access**: email, password, provider ids, sessions, API tokens,
  push tokens, bans, age fields.
- **Money**: purchases, entitlements, payment charges. Nobody loses what they
  paid for.
- **Rows another player shares**: friendships, groups, parties, lobbies, chat,
  notifications, invites, tournaments, results, reports. Undoing them changes
  someone else's account.
- **What already left the server**: emails, pushes, payment provider calls,
  Oban jobs.

### Currency bought since the point

A host grants bought currency from `after_purchase_fulfilled/1` under a reason
of its own, so core cannot tell a bought coin from an earned one. Two things
cover it:

- The preview lists every ledger entry since the point, summed by reason.
- `keep_reasons:` names the reasons whose entries stay. The restored balance is
  the point's balance plus the kept entries.

### Quest reward keys

A quest reward's idempotency key is built from the progress row:
`quest:<progress id>:<claim count>:<index>`. Put an old row back under its old
id and the next claim makes a key the ledger already holds, so the grant is
taken for a replay and the player gets nothing.

So a restored `quest_progress` row is inserted under a **new id**. Its later
claims make new keys, and the ledger keeps every old one. Nothing references
`quest_progress.id`. One exception: a row the backup caught mid-grant
(`claimed_at` set, `rewards_granted_at` nil) keeps its id, so the retry that
finishes it cannot pay twice.

A host that builds its own keys from state a restore moves back has the same
trap, and the hook is where it handles it. The docs say so.

## Applying it

1. **Lock** the account: `Gamend.Lock.serialize/3` on a `:player_restore`
   namespace, so two restores of one player queue.
2. **Take the player offline**: revoke tokens (`Accounts.revoke_all_tokens/1`),
   leave lobby and party, cancel matchmaking (`Matchmaking.cancel/1`), and
   close open connections. `GamendWeb.AccountKicks` closes them today only for
   a deleted account; it learns a second message for a restored one.
3. **Write** every area in one transaction (`Gamend.AfterCommit.transaction/2`),
   through each context's own functions with `skip_hooks: true`, so caches are
   evicted and realtime updates go out after the commit.
4. **Report** what changed: the plan below, logged, and returned.

A failure in any area rolls all of them back.

## API

```elixir
# What a restore would change. Writes nothing.
{:ok, plan} = Gamend.Accounts.Restore.preview(user_id, ~U[2026-12-28 09:00:00Z],
  source: backup_repo,          # absent: wallets and item quantities only
  areas: [:wallets, :inventory, :kv, :quests, :leaderboards, :profile, :host],
  keep_reasons: ["purchase"]
)

# plan.areas.wallets
#=> [%{currency: "gold", now: 1200, at_point: 300, kept: 500, after: 800,
#      since: [%{reason: "purchase", delta: 500}, %{reason: "quest", delta: 400}]}]

{:ok, result} = Gamend.Accounts.Restore.apply(plan, by: admin_id)
```

`apply/2` refuses a plan whose account changed since the preview
(`{:error, :stale_plan}`): the plan carries the newest ledger entry id and the
user's `updated_at` it was made from.

From a release, with a backup:

```bash
bin/gamend_host eval 'Gamend.Release.restore_user("<user id>", "2026-12-28T09:00:00Z", url: "ecto://…/gamend_recovered")'
```

It prints the plan and stops. `apply: true` writes it.

## Admin

On a user's page, **Restore…**: pick a time, see the plan, confirm. It works
from the ledgers alone, so it needs no backup and covers wallets and inventory.
Each restore entry in the ledger carries `%{restore_id, point, by}` in its
metadata, which is the record of who did it and when. API parity under
`/api/v1/admin/users/:id/restore`.

## Phases

1. **From the ledgers.** `preview/3` and `apply/2` for wallets and item
   quantities, the offline step, the admin action, docs. No backup involved.
2. **Read one player from a backup.** `Convert`'s source repo and schema
   loading, filtered by user. KV and profile data. `Release.restore_user/3`.
3. **Quests, leaderboards and the host hook.**
4. **Cloud.** A restore point restored to a scratch database, handed to
   phase 2.

## What this deliberately does not do

- **Merge.** A restore replaces. "Give back what is missing and lower nothing"
  is `GuestMerge`'s rule and a different feature.
- **History for KV, quests and leaderboards.** They go back only to a backup.
  Versioned KV is [cloud-saves.md](cloud-saves.md)'s subject.
- **Many players at once.** A bug that hit a thousand accounts wants a script
  that repairs that bug.
- **Stored files.** Avatars and objects in `Gamend.Storage` are not in a
  database backup.

## Alternatives considered

- **Whole-server restore, then copy the other players forward.** Backwards: it
  stops the server and risks everyone to fix one account.
- **Load the backup's player as a temporary account and run `GuestMerge`.**
  Nearly free, but it can only add. Damaged values stay damaged.
- **Edit or delete ledger entries back to the point.** Loses the idempotency
  keys written since, so a retried purchase or reward is granted twice.
- **`pg_restore` of chosen tables.** It cannot filter rows: every player's rows
  in that table go back.

## Definition of done (CONTRIBUTING)

- [ ] `Gamend.Accounts.Restore` in core: `preview/3`, `apply/2`; no web
      concerns. `:player_restore` added to `Gamend.Repo.AdvisoryLock`.
- [ ] Balance at a point read from the ledgers, on SQLite **and**
      `GAMEND_DB_ADAPTER=postgres`; refused with a clear error when retention
      has pruned past the point.
- [ ] One ledger entry per currency and item changed, reason `restore`; no
      ledger row edited or deleted; `keep_reasons:` covered by tests.
- [ ] A restored quest row takes a new id; a claim after a restore is paid; the
      mid-grant row keeps its id and is not paid twice. All three tested.
- [ ] The player is offline before the first write: tokens revoked, lobby,
      party and matchmaking left, connections closed.
- [ ] One transaction: a failure in any area leaves every area as it was.
- [ ] Caches evicted and realtime updates sent for each area written.
- [ ] `restore_user_data/3` declared in `Gamend.Hooks`, defaulted, documented,
      with the key trap named.
- [ ] A backup behind this release is migrated before it is read; one ahead is
      refused.
- [ ] Admin action with preview and confirm; API parity; `api_spec.ex`.
- [ ] Docs: an Operations page, and the backup README's restore section points
      to it. CHANGELOG, i18n.
- [ ] `mix format`, `mix credo --strict`, full `mix test` green; `mix gen.sdk`
      clean.
