---
icon: hero-arrow-path-rounded-square-solid
---

# Turn-based matches

A match with rounds, hidden moves and a clock is a process of your plugin, one per lobby: it holds the live state in memory and writes a checkpoint as each round ends. Core has no match engine and needs none. A plugin is an OTP application, so it runs its own supervised processes.

`modules/plugins_examples/example_turn_based` is a whole one to copy: rock, paper, scissors for two, from the queue to the results. Its rules are one module of plain functions (`Duel`). Replace that and keep the rest.

## Who does what

| Need | Where it is |
|---|---|
| Finding and seating the players | [Matchmaking](/docs/matchmaking); `after_matchmaking_matched/2` starts the match |
| The live state, one move at a time | The match's process |
| The clock | A timer in the same process |
| Hidden moves | The view each player is sent |
| Reconnecting | One hook call that answers that view |
| Surviving a restart | A checkpoint in [KV](/docs/key-value), scoped to the lobby and `:server_only` |
| Who won | [Results](/docs/results), one per player |

## The process

Give the plugin a supervision tree with `mod:` in its `mix.exs`, and start one child per match under a `:global` name:

```elixir
# mix.exs
def application do
  [mod: {MyGame.Application, []}, env: [hooks_module: MyGame.Hooks]]
end

# MyGame.Application
children = [{DynamicSupervisor, name: MyGame.Matches, strategy: :one_for_one}]

# MyGame.Match: one per lobby, on every connected instance
GenServer.start_link(MyGame.Match, lobby_id, name: {:global, {MyGame.Match, lobby_id}})
```

A process takes its messages one after another. Two moves sent together, a move racing the clock and a player leaving are all put in an order, with no lock. A player whose socket is on another instance reaches the same process.

Make the child `restart: :temporary` and start it when it is first needed. After a crash or a deploy, the next call from either player starts it again from the checkpoint.

Keep the process, the rules and the writes in modules of their own: every public function of the hooks module can be called by a client.

## Moves

A client calls a function of the plugin, over the socket or HTTP. The caller says who is playing, never an argument:

```elixir
def duel_move(round, choice) do
  %{id: user_id, lobby_id: lobby_id} = Gamend.Hooks.caller_user()
  Match.move(lobby_id, user_id, round, choice)
end
```

A move names its round. One that arrives late is refused (`stale_round`) instead of being played in the next round. The same move sent twice is no error, so a client that got no answer sends it again.

## What each player sees

After every change, push each player the whole match as they may see it, on their own channel:

```elixir
Gamend.Realtime.push_to_user(user_id, "example_duel_state", view)
```

- The opponent's choice is not in the view, only that there is one. What a client is never sent, it cannot show. Lobby metadata and a KV row members can read are the wrong place for it.
- The same view answers a call (`duel_state`), which a client makes as it opens the match and after a reconnect.
- It carries a `version` that only grows, made of the checkpoint's revision and never of a clock. A push and an answer can arrive in either order, and the client keeps the highest.
- It carries `deadline_at_ms`, so a client draws the countdown itself. When that time passes and nothing new comes, the client calls `duel_state`: that call is what brings a match back after a crash.

The event is declared in the plugin's `realtime_events/0`, as [server scripting](/docs/server-scripting) says.

## The clock

```elixir
Process.send_after(self(), {:time_up, round}, round_ms)

def handle_info({:time_up, round}, %{duel: %{round: round}} = match), do: end_round(match)
def handle_info({:time_up, _earlier_round}, match), do: {:noreply, match}
```

The message names its round, so a timer that fires just as a move ends the round does nothing. A disconnected player needs no case of their own: the clock ends their rounds. Decide what a round nobody plays means, and end the match after a few, or it runs until the lobby is swept.

`Gamend.Jobs.enqueue_in/4` is for deadlines of hours or days, such as correspondence chess. It survives a restart, and it is too coarse for seconds.

## What is written, and when

A move writes nothing. The end of a round is one transaction, under a lock on the lobby, and players are told after it commits:

```elixir
Gamend.Lock.serialize("example_duel", lobby_id, fn ->
  # 1. the checkpoint, only over the revision this process wrote last
  # 2. the round, in each player's result
  # 3. at the end: the outcome, and Results.finish/1
end)
```

The revision is what makes the match end once. A process moves it as it starts, too. Should two processes ever run one match (instances that lost sight of each other), the older one is refused at its next write and stops, whoever called it is answered `try_again`, and the next call finds the match as it was written.

| What happens | The match |
|---|---|
| The process crashes, or its instance goes | Goes on from the start of the round it was in, with the next call. Choices of that round are made again |
| Nobody comes back | Its lobby is swept (`GAMEND_RETENTION_ABANDONED_LOBBY_MINUTES`, 15), which ends it as below |
| A player leaves the lobby | `after_lobby_leave/2`: the other one wins |
| The lobby is deleted | `after_lobby_deleted/1`: its open results are closed as `void`. Core closes none by itself |
| It ends | The results are finished, then the plugin deletes the lobby and both may queue again |

Write more often if losing a round is too much, or never if a match may be lost. Pay a reward in the same transaction, with an `idempotency_key` made of the lobby's id.

## Several instances

The instances must be [connected](/docs/scaling#connecting-the-instances). The process's name and the pushes both travel over that connection. Redis alone does not carry them.

## Without a process

A slow game, with a move every few minutes or more, needs none. Keep the state in a lobby's KV row and change it under `Gamend.Lock.serialize/3`, as in [`Gamend.Lock`](https://docs.gamend.org/Gamend.Lock.html). Every move is then a write, and deadlines are jobs.

## Try it

Load the example ([building a plugin](/docs/server-scripting#building-a-plugin)), queue two online players with `{"match_params": {"mode": "duel"}}` at `POST /api/v1/matchmaking/tickets`, then have each call:

```json
{"plugin": "example_turn_based", "fn": "duel_move", "args": [1, "rock"]}
```

First to two rounds wins, a round is 15 seconds, and the lobby closes itself at the end.
