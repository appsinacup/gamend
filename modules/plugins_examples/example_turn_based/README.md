# Turn-based match plugin

Rock, paper, scissors for two, from the matchmaking queue to the results: an
example of a match with rounds, hidden moves, a clock and its own process. The
guide written around it is [Turn-based matches](../../../priv/docs/40-gameplay/35-turn-based-matches.md)
(`/docs/turn-based-matches`).

| File (`lib/gamend/modules/`) | Is |
|---|---|
| `example_turn_based.ex` | The hooks, and the two functions a client calls |
| `example_turn_based/duel.ex` | The rules, as plain functions. Replace this one for a game of your own |
| `example_turn_based/match.ex` | One process per match: live state, moves in turn, the clock |
| `example_turn_based/store.ex` | The checkpoint and the results |
| `example_turn_based/application.ex` | The supervision tree |

## Build

- `cd modules/plugins_examples/example_turn_based`
- `mix deps.get`
- `mix plugin.bundle`

Then start the server with `GAMEND_CONTENT_PLUGINS_DIR=modules/plugins_examples`,
or reload the plugins on the Admin Plugins page.

## Play

Queue two online players with `{"match_params": {"mode": "duel"}}` at
`POST /api/v1/matchmaking/tickets`. Each gets the match as they may see it, as
the event `example_duel_state` on their user channel, and calls:

| `fn` | `args` | Answers |
|---|---|---|
| `duel_state` | `[]` | The same view: on opening the match, and after a reconnect |
| `duel_move` | `[round, "rock"]`, or `"paper"`, `"scissors"` | The view after the move, or `stale_round`, `already_chosen`, `invalid_choice` |

`no_match` means there is none, or it is over: the result says how it ended.
`try_again` means the match moved to another instance: ask once more.

A client also calls `duel_state` when `deadline_at_ms` passes and no new view
came: that puts back a match whose server went away.

A round is 15 seconds: `round_ms` in `mix.exs`.

## Tests

`apps/gamend_core/test/gamend/hooks/example_turn_based_test.exs` builds this
plugin, loads it and plays it against the real server code.
