# `Gamend.Reports.Kinds.Player`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/reports/kinds/player.ex#L1)

The built-in report kind about another player's account: cheating, an
exploit, griefing, a name. What is wrong need not have been said in chat;
a message is reported with `Gamend.Chat.Reports` instead.

The subject is `%{"id" => user_id}`. The snapshot keeps the names the
account had when it was reported, since a reported name is often changed
before anyone reads the report. The duplicates key is the account's id
alone, which `Gamend.Reports` relies on (`Gamend.Reports.player_id/1`): a
host's own kind with this key keeps it so.

Filed from the API and the host's code, not from `/report`: a player is
reported from where they are met (a match, a board), never looked up.

It closes as `actioned` or `dismissed`, never `fixed`, so what a host pays
for a fixed report is not paid for reporting players.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
