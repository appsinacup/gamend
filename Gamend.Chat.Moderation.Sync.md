# `Gamend.Chat.Moderation.Sync`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/chat/moderation/sync.ex#L1)

Keeps the node-local word blocklist (`Gamend.Chat.Moderation.Cache`) in step
with the database and the other app instances (`Gamend.CacheSync`). Mutes
are chat bans, kept in step by `Gamend.Bans.Sync`.

Its load first imports the game's own lists not in the database yet
(`Gamend.Chat.Moderation.import_game_lists/0`).

# `child_spec`

Returns a specification to start this module under a supervisor.

See `Supervisor`.

# `start_link`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
