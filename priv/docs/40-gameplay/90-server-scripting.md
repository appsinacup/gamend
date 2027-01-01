---
icon: hero-command-line-solid
---

# Server-side scripting & hooks

[Scripting Interface](https://docs.gamend.org/Gamend.Hooks.html)

The application exposes a lightweight server-side scripting surface via the `Gamend.Hooks` behaviour. Hooks let you run custom code on lifecycle events (eg. user register/login, lobby create/update) and optionally expose RPC functions.

Hooks can be written in **Elixir** (this guide), in **GDScript** (see [GDScript hooks](/docs/gdscript-hooks)), or in any other BEAM language; see [Other BEAM languages](#other-beam-languages-gleam-lfe-erlang) below.

## Add a lifecycle callback

Implement the behaviour in a hooks module. `use Gamend.Hooks` gives every callback a default, so you write only the ones you need:

```elixir
# your_hook_module.ex

defmodule MyApp.HooksImpl do
    use Gamend.Hooks

    @impl true
    def after_user_register(user) do
        # safe database update (non-blocking in hooks is recommended)
        Gamend.Accounts.update_user(user, %{metadata: Map.put(user.metadata || %{}, "from_hook", true)})
    :ok
    end

    @impl true
    def after_user_updated(_user) do
        # React to any user profile change (metadata, display name, etc.)
        :ok
    end
end
```

### Loading hooks via OTP plugins

Hooks are loaded from OTP plugin applications under `modules/plugins/*`. You can override the plugins directory using:

```bash
GAMEND_CONTENT_PLUGINS_DIR=modules/plugins
```

Each plugin is an OTP app directory with an `ebin` folder containing a `.app` file and compiled `.beam` modules. The plugin's `.app` env must include a `hooks_module` entry pointing at the module name.

### Building a plugin

The server loads `ebin/`, not your source, so rebuild after every change:

| Where | How |
|---|---|
| Anywhere with Elixir | `mix deps.get && mix plugin.bundle` in the plugin (`mix bundle` for a GDScript plugin) |
| The admin **Config** page | **Build bundle** on the plugin, then **Reload plugins** |

The **Build bundle** button runs Mix when the server itself runs under Mix (development, the Docker `full` image). The [downloadable engine](/docs/standalone) and the `release` image have no Mix; there the button, and `gamend plugin.bundle` from the command line, compile the plugin with the compiler inside the release, Elixir and GDScript alike, with no Elixir install needed (a `mix` on the PATH is ignored: it belongs to another Elixir install). A plugin that is loaded is stopped for that build and started again afterwards, on the new bundle, or on the old one when the build fails (the old `ebin/` is only replaced by a build that succeeded).

Without Mix the build has limits:

- **Dependencies**: only what the engine already ships (Phoenix, Jason, Req, Ecto, Protobuf, Telemetry, …) or what the plugin carries prebuilt in `deps/<dep>/ebin` (which `mix plugin.bundle` leaves behind). `gamend_sdk` and `gamend_plugin_tools` are ignored. Any other dependency fails the build, named; there is no Hex to fetch it from.
- **`mix.exs` is read, not run**: only literal values count (`app`, `version`, `elixirc_paths`, `extra_applications`, `mod`, `env`), including module attributes and `deps()`-style helpers that return a literal. Without a literal `hooks_module`, the one module with `use Gamend.Hooks` is picked (for GDScript, the script named after the plugin). `config/config.exs` is not loaded.
- **No Erlang sources, no Gleam**: build those with their own toolchain and drop the bundle in.
- **Protocols are consolidated**: a `defimpl` of an engine protocol (`Jason.Encoder`, `String.Chars`) compiles but has no effect, and the compiler says so. Convert with a function of your own instead.

### Gating resource creation with before hooks

"Before" hooks let you block operations or modify attributes before they are persisted. For example, `before_group_create/2` receives the full user struct and the group attributes map, so you can check metadata (coins, level, etc.) to decide whether the user is allowed to create a group:

```elixir
@impl true
def before_group_create(user, attrs) do
  coins = get_in(user.metadata, ["coins"]) || 0

  if coins >= 50 do
    {:ok, attrs}
  else
    {:error, :not_enough_coins}
  end
end
```

Other "before" hooks follow the same pattern: `before_lobby_create/1`, `before_lobby_join/3`, `before_group_join/3`, `before_user_update/2`. Return {:ok, attrs} (or the appropriate tuple) to allow, {:error, reason} to reject. At registration time, before_user_register/2 receives the tentative user and the registration attrs (including the generated username) on every signup path (email, device, and OAuth) and may adjust the attrs or abort. Tournaments have their own hook family (before/after_tournament_register, before_tournament_leave, tournament_match_ready, tournament_match_expired, before_tournament_result, after_tournament_match_resolved, after_tournament_finished); see the Tournaments guide for the match resolution contract. One of them runs at a different point from the rest: before_tournament_register runs after the player's seat is taken, with it held, so a full tournament or a repeated request never reaches it and the entry fee can be charged there; a refusal gives the seat back (the Tournaments guide, *Registration and the entry fee*). Matchmaking has its own family too (before_matchmaking_join, after_matchmaking_join, after_matchmaking_cancel, matchmaking_form_matches, matchmaking_seat_match, after_matchmaking_matched); see the Matchmaking guide. Three hooks replace built-in logic rather than gating it: matchmaking_form_matches/2 hands you a whole queue bucket and lets you group it yourself, matchmaking_seat_match/1 answers where a formed match sits and whether its players are asked first, and validate_username/1 answers `:ok`, `{:error, message}` or `:default` for a normalized handle in place of core's character rules (length, uniqueness and invisible characters stay with core; see the Authentication guide). One adds to it: validate_password/1 gets a new password in plain text once core accepts its length and characters, and answers `:ok` or `{:error, message}`. Never log or store it.

### Checking names and avatars

`before_user_update/2` is asked before a username, a display name or an avatar changes. Its attrs hold only what is changing, under `"username"`, `"display_name"` or `"profile_url"`:

```elixir
@impl true
def before_user_update(_user, %{"display_name" => name} = attrs) do
  if MyGame.Words.clean?(name), do: {:ok, attrs}, else: {:error, "Pick another name."}
end

# An icon picked on the settings page: nothing to look at.
def before_user_update(_user, %{"profile_url" => "/icons/" <> _} = attrs), do: {:ok, attrs}

def before_user_update(user, %{"profile_url" => url} = attrs) do
  with key when is_binary(key) <- Gamend.Accounts.avatar_key(user.id, url),
       {:ok, bytes} <- Gamend.Storage.get(key) do
    if MyGame.Images.allowed?(bytes), do: {:ok, attrs}, else: {:error, "Pick another picture."}
  else
    _ -> {:error, "Pick another picture."}
  end
end

def before_user_update(_user, attrs), do: {:ok, attrs}
```

An avatar is asked about when a player uploads one or picks an icon, and when a sign-in provider's picture is copied. The player keeps the avatar they had, and a refused picture is deleted from storage. Over the API a refused avatar is `403 rejected` with the reason as its `message`. The hook has `GAMEND_HOOKS_CALL_TIMEOUT_MS` to answer, and one that raises or runs out of time refuses the change. The [chat word filter](/docs/chat#names) already checks names, with no plugin. Names at sign-up go through `before_user_register/2`.

To hold a change until a person has looked at it, refuse it and keep what was asked for:

1. In the hook, store the request (`Gamend.KV.put/4`, made `:server_only` by `before_kv_get`) and answer `{:error, "Waiting for review."}`. Copy a picture first (`Gamend.Storage.put/3`), under a prefix that is not in `GAMEND_STORAGE_PUBLIC_PREFIXES`.
2. List the requests on an admin page of your own, linked from `/admin` with `GamendWeb.AdminCard`.
3. To approve, mark the request approved, then call `Gamend.Accounts.update_username/2`, `update_user_display_name/2`, or `set_uploaded_avatar/2` with the picture copied back under a `Gamend.Storage.build_key("avatars", user.id, "avatar.png")` key. The hook is asked again, so let an approved request through.

### Declaring what your plugin contributes

Four optional callbacks tell the server what your game adds, so it shows up in the admin Runtime and Settings pages next to the built-in surface instead of being invisible. Notification codes are enforced: the server never reads a notification's type, so an undeclared code would be delivered and silently ignored by every client. It is rejected at write time instead. Realtime events are enforced at the push site for the same reason. Env vars are declaration only, since a plugin can always read one directly. The roles your groups have are declared the same way, with `group_roles/0`: see [Groups](/docs/groups#roles).

```elixir
def notification_types do
  %{"rival_online" => "A rival the player follows came online"}
end

def realtime_events do
  %{"quest_progress" => "An objective counter moved"}
end

# Optional: a declared event's Protobuf message (a `use Protobuf` module),
# for sockets connected with ?format=protobuf.
def realtime_schemas do
  %{"quest_progress" => MyGame.QuestProgress}
end

def env_vars do
  [%{name: "MYGAME_DIFFICULTY", default: "normal", description: "Global difficulty"},
   %{name: "MYGAME_MAX_BOTS", default: 8, description: "Bots per match"},
   %{name: "MYGAME_TUTORIAL", default: true, description: "Show the tutorial"},
   # Masked wherever its value is shown, and kept encrypted by a host that stores it.
   %{name: "MYGAME_ANALYTICS_KEY", default: "", description: "Analytics API key", secret: true}]
end

# The type comes from the default, so reads are already coerced —
# no String.to_integer/1 or == "true" at each call site.
Gamend.Config.get("MYGAME_MAX_BOTS")   # 8 (integer)
Gamend.Config.get("MYGAME_TUTORIAL")   # true (boolean)

# Pushing a declared event to one player — rides the existing
# user:<id> channel, so the client needs no new subscription.
Gamend.Realtime.push_to_user(user.id, "quest_progress", %{id: 7, step: 2})
```

`realtime_schemas/0` maps events the plugin itself declares in
`realtime_events/0` to their message modules: a protobuf client gets that
event on its user channel as the message, and as JSON when it has no schema
or the payload carries a key the message lacks. A schema for an undeclared
event, or a module that is not a Protobuf message, is logged and ignored.

Codes and event names are global: if two plugins declare the same one, the first in name order wins and the loser is logged. See example_hook for a working set.

### Quest hooks

before_quest_claim/3 can veto a player's claim (return an error tuple to reject; anything else allows; it never rewrites its args, and auto_claim quests skip it). It also runs before a redemption code is spent, with a progress row not yet written (`id` nil, `code_id` set), so a game can refuse a code: see the Quests guide. after_quest_completed/1 and after_quest_claimed/1 observe the progress row asynchronously: chain the next quest, feed analytics, or push a custom notification. Report custom gameplay events from any hook with Gamend.Quests.report_event/4:

```elixir
@impl true
def before_quest_claim(_user_id, quest, _progress) do
# Example: event quests only claimable while the event runs
  if quest.ends_at && DateTime.compare(DateTime.utc_now(), quest.ends_at) == :gt do
    {:error, :event_over}
  else
    :ok
  end
end

@impl true
def after_quest_completed(progress) do
# Advance your own systems when a quest completes
  MyGame.Story.on_quest_completed(progress.user_id, progress.quest_key)
  :ok
end

# From any hook: count a custom event toward matching quests
def on_enemy_killed(user_id, map) do
  Gamend.Quests.report_event(user_id, "enemy_killed", 1, %{"map" => map})
end
```

### Push hooks

before_push_send/2 runs once per recipient before any delivery job is enqueued. It receives the user id and the message as a string-keyed map; return {:ok, message} to allow (optionally rewritten, and the result is re-validated against the push limits) or {:error, reason} to drop the push for that user. It is where per-user opt-out, quiet hours, or moderation belong. after_push_sent/3 observes each device's final outcome: "delivered", "invalid" (token disabled), or "failed". Send a push from any hook with Gamend.Push.send_to_user/2. Delivery is queued, retried, and never blocks the caller:

```elixir
@impl true
def before_push_send(user_id, message) do
  # Example: respect a per-user mute stored in KV
  case Gamend.KV.get("push_muted", user_id: user_id) do
    {:ok, %{value: %{"muted" => true}}} -> {:error, :muted}
    _ -> {:ok, message}
  end
end

# From any hook: ping an offline player
def on_turn_ready(user_id, match_id) do
  Gamend.Push.send_to_user(user_id, %{
    "title" => "Your move!",
    "body" => "It is your turn.",
    "data" => %{"match_id" => match_id},
    "collapse_key" => "turn-#{match_id}"
  })
end
```

### Chat moderation hooks

Core already enforces the word filter and mutes inside `before_chat_message`: a
blocked word or a muted sender never reaches your hook. Two hooks observe what
core did: `after_chat_message_reported/1` fires when a player reports a message
or the filter files one itself (`reporter_id` is nil then), and, since a mute is
a chat ban, `after_ban_created/1` fires with `kind: :chat` whenever anyone is
muted, by an admin, lobby host, group admin, party leader or a plugin (see Ban
hooks below). Both are fire-and-forget; the report is already queued and the
mute already in effect. They are where a strike policy lives,
since core deliberately ships none:

```elixir
@impl true
def after_chat_message_reported(report) do
  open = Gamend.Chat.count_reports(%{"reported_user_id" => report.reported_user_id, "status" => "open"})

  # Three open reports and you sit out an hour.
  if open >= 3 do
    Gamend.Chat.mute_user(report.reported_user_id, "global", nil, %{
      "expires_at" => DateTime.add(DateTime.utc_now(), 3600, :second),
      "reason" => "auto: #{open} open reports"
    })
  end

  :ok
end

@impl true
def after_ban_created(%{kind: :chat} = mute) do
  Gamend.Push.send_to_user(mute.user_id, %{
    "title" => "You have been muted",
    "body" => mute.reason || "Chat is disabled for you."
  })
end

def after_ban_created(_ban), do: :ok
```

### Ban hooks

A plugin bans an IP address or an account with `Gamend.Bans` (`source: :plugin`), and mutes with `Gamend.Chat.mute_user/4`, which places a chat ban; a banned account still signs in and reads `GET /me`, which carries its ban, and every other call refuses it. `after_ban_created/1` fires for every ban placed, by anyone. `after_ban_lifted/1` fires once for every ban that ends: lifted by an admin or plugin, replaced by a new ban on the same target (`lifted_at` is set for both), or run out (`lifted_at` is nil). Both are fire-and-forget.

```elixir
# Caught three times: a week out.
Gamend.Bans.ban(:account, user_id,
  expires_at: DateTime.add(DateTime.utc_now(), 7, :day),
  reason: "Speed hack",
  source: :plugin
)

@impl true
def after_ban_lifted(%{kind: :account, user_id: user_id, lifted_at: nil}) do
  Gamend.Push.send_to_user(user_id, %{"title" => "Your suspension is over"})
end

def after_ban_lifted(_ban), do: :ok
```

### Ready check hooks

before_ready_check_open/2 can veto a check before it opens (veto-only: it never rewrites its args). after_ready_check_passed/1 is the "everyone answered ready" callback, the natural place to start the match. after_ready_check_failed/3 receives (check, reason, not_ready) where reason is "declined" (a matchmaking accept check only; a "no" on a ready check leaves it pending), "timeout" or "cancelled". Core deliberately does nothing on failure: it kicks nobody, deletes no lobby and moves no lobby state, so whether a slow player is removed is your decision. Note that ready state gates nothing by itself. Wire it to your own start in before_lobby_state_change:

```elixir
@impl true
def after_ready_check_passed(%{lobby_id: lobby_id}) when is_binary(lobby_id) do
  Gamend.Lobbies.transition_state(Gamend.Lobbies.get_lobby(lobby_id), "starting")
end

# Refuse to start until the last check passed
@impl true
def before_lobby_state_change(lobby, _from, "playing") do
  if Gamend.ReadyChecks.passed?(lobby), do: :ok, else: {:error, :not_ready}
end

# Bots cannot press a button — answer for them
def ready_up_bots(check, bot_ids) do
  Enum.each(bot_ids, &Gamend.ReadyChecks.answer_for(check, &1, true))
end
```

### Exposing an RPC function

Hooks modules can also export arbitrary functions:

```elixir
defmodule MyApp.HooksImpl do
  use Gamend.Hooks

  def hello_world(name) do
    {:ok, "Hello, #{name}!"}
  end
end
```

You can now call this function via the API (or better yet from a client SDK), e.g.:

```bash
curl -X POST https://your-gamend.com/api/v1/hooks/call \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"plugin":"my_game_hook","fn":"hello_world","args":["Alice"]}'
```

The answer is `{"data": <whatever the function returned>}`. An `{:error, reason}` from the function answers 400 with `reason` as the `error` code when it is a snake_case atom (so a game can switch on `not_enough_gold`), and `hook_error` with the detail in `message` otherwise. Arguments none of the function's clauses accept answer 400 `function_clause`. A function that raises answers 500 `exception` with no detail, since the message can carry whatever the plugin touched; the server log has it with the stack trace. The channel's `call_hook` reply carries the same codes. An unknown plugin or function is 404 (`plugin_not_found`, `not_implemented`), a hook that times out 504. `GET /api/v1/hooks` pages through what a client may call, each entry naming its `plugin` and `fn` exactly as the call takes them.

**Calls a client may send twice.** A client that got no reply sends the call again, and a function that grants or spends would then run twice. A call that carries an idempotency key runs once: the `Idempotency-Key` header over HTTP, `idempotency_key` beside `args` on the channel and the DataChannel. The key is tied to the caller, the function and its arguments, and a repeat answers what the first call returned, on any of the three transports. Your own `{:error, reason}` is kept and replayed too. Arguments no clause accepts, and a call refused before your function ran, free the key. A function that raised or timed out leaves it at `idempotency_outcome_unknown`, since part of it may have run; the codes and how long a key lasts are in [Safe retries](/docs/api-conventions#safe-retries). A plugin needs no code for any of this.

Inside the function, `Gamend.Hooks.idempotency_key/0` is a token for this caller, function and key (`nil` when the client sent none). Pass it on as a ledger key and the grant itself is also once-only, whatever happens to the reply:

```elixir
def claim_level_reward(level) do
  user = Gamend.Hooks.caller_user()
  key = Gamend.Hooks.idempotency_key() || "level_reward:#{user.id}:#{level}"
  Gamend.Economy.grant(user.id, "coins", 50, reason: "level_reward", idempotency_key: key)
end
```

### Exposing an RPC function from the host app

A host app (the Mix project that runs Gamend) can answer client calls from its own code, beside its plugins. Name the module and the name clients call it under:

```elixir
# config/config.exs
config :gamend_core, :host_rpc_modules, %{"word_games" => MyApp.WordGamesRpc}
```

```elixir
defmodule MyApp.WordGamesRpc do
  def start_round(game, lang) do
    case Gamend.Hooks.caller_user() do
      %Gamend.Accounts.User{} = user -> MyApp.Rounds.start(user, game, lang)
      _ -> {:error, :not_authenticated}
    end
  end
end
```

A client calls it as a plugin: `{"plugin":"word_games","fn":"start_round","args":["match","fr"]}`, over HTTP, the user channel or the DataChannel. Every public function of the module is callable, with the same caller, limits, reserved names, timeout and error codes as a plugin's; keep the module for calls only, never a lifecycle hook (`:host_hook_modules` is for those). A name a plugin also has is the plugin's, and the server logs a warning when the plugins load. `GET /api/v1/hooks` lists the module's functions under its name. Host calls take JSON arguments and reply JSON: there are no typed protobuf schemas for them.

### Server-only privileges

A few domain functions accept options that the HTTP and channel surfaces never pass, so they are reachable only from server-side code. The main one is seating a player in a locked lobby:

```elixir
# Join succeeds even though the lobby is locked
Gamend.Lobbies.join_lobby(user, lobby_id, %{bypass_lock: true})
```

Useful for reconnects, admin tooling, or seating a late player into a match already in progress. Capacity and blacklist checks still apply: bypass_lock only skips the lock, so it cannot be used to overfill a lobby or to put two players who blocked each other together.

### Background jobs & scheduling

For work that must survive a restart, retry on failure, or run later, enqueue a hook as a durable background job instead of doing it inline. Args are stored as JSON, so callbacks receive a string-keyed map:

```elixir
# Run now, retried with backoff on failure
Gamend.Jobs.enqueue_hook(:on_welcome_email, %{"user_id" => user.id})

# Run in 24 hours
Gamend.Jobs.enqueue_in(24 * 60 * 60, :on_trial_reminder, %{"user_id" => user.id})

def on_welcome_email(%{"user_id" => user_id}), do: :ok
```

For recurring work, register cron-like schedules from your after_startup hook. These are durable and distributed-safe, and exactly one instance runs each job per period:

```elixir
def after_startup do
  Gamend.Schedule.hourly(:on_hourly)
  Gamend.Schedule.daily(:on_morning_report, hour: 9)
  Gamend.Schedule.cron(:sweep, "*/15 * * * *", :on_every_15m)
  :ok
end
```

Hours and cron fields are read on the server's clock: UTC unless `GAMEND_CLOCK_TIME_ZONE` names a zone. See [Background jobs](/docs/background-jobs).

### Long-lived processes

A plugin is an OTP application, so it can run processes of its own: a match, a queue, a cache. Name a supervision tree with `mod:` in `mix.exs`; the server starts it with the plugin and stops it before a reload.

```elixir
def application do
  [mod: {MyGame.Application, []}, env: [hooks_module: MyGame.Hooks]]
end
```

A `:global` name makes a process one per cluster, when the instances are [connected](/docs/scaling#connecting-the-instances). [Turn-based matches](/docs/turn-based-matches) is a worked example: one process per match, with a clock and a checkpoint.

### Virtual economy (wallets)

Grant and spend virtual currency from hooks. Currencies are free-form codes; every change is atomic and recorded in a ledger, so two concurrent spends can never overspend:

```elixir
# On match win, reward the player
Gamend.Economy.grant(user_id, "gold", 100, reason: "match_reward")

# Charge for a store item; refuses to go negative
case Gamend.Economy.spend(user_id, "gold", 30, reason: "store_purchase") do
  {:ok, balance} -> {:ok, %{"gold" => balance}}
  {:error, :insufficient_funds} -> {:error, "not enough gold"}
end

Gamend.Economy.balances(user_id)   # => %{"gold" => 70}

# Items work the same way, via Gamend.Inventory
Gamend.Inventory.grant_item(user_id, "health_potion", 3)
Gamend.Inventory.consume_item(user_id, "health_potion", 1)  # {:error, :insufficient_items} if empty
```

Pass idempotency_key: so an at-least-once job or a client retry can't double-apply. These are server-authoritative: clients only read their wallet (GET /me/wallet).

React to changes made anywhere (admin, jobs, another plugin) with the after_wallet_changed / after_inventory_changed hooks:

```elixir
def after_wallet_changed(%{user_id: id, currency: cur, balance: bal, delta: d}) do
  # e.g. sync a Discord role when coins cross a threshold
  :ok
end
```

### What works, and what to avoid

- Keep hooks fast and resilient: avoid long blocking work in the main request path. Use `Task.start` for best-effort background work, and `Gamend.Jobs.enqueue_hook/3` for work that must survive a restart or retry on failure ([background jobs](/docs/background-jobs)).
- When returning values from lifecycle hooks, prefer a `{:ok, map}` shape for "before" hooks that may modify attrs. Return `{:error, reason}` to reject flows; domain code will convert to `{:hook_rejected, reason}`, and the API answers it `403 rejected` with the reason as `message` (a string as written, anything else `inspect`ed), so return words a player can read.
- Do not return structs as hook results intended to be used as params; always return plain maps when you intend to pass modified params into changesets.
- Tests that modify global plugin configuration (eg. `GAMEND_CONTENT_PLUGINS_DIR` ) should run serially (`async: false`) and restore env via `on_exit` to avoid cross-test races.
- Be careful modifying user or lobby data from hooks: reuse high-level domain functions (eg. `Gamend.Accounts.update_user/2`, `Gamend.Lobbies.update_lobby/2` ) so changes are validated and broadcast consistently.

## Server signals

Hooks are request-shaped: something happens, your code runs, it returns. When
one part of a plugin needs to *wait* for another part, use `Gamend.Signals`,
the server's answer to Godot's `signal` / `emit` / `await`. Signals are scoped
to your plugin, so two plugins can use the same name without colliding, and
they ride `Phoenix.PubSub`, so an emit reaches every node in a cluster.

```elixir
# One hook finishes a level and announces it — :ok whether or not
# anyone is listening; an unheard signal is dropped, as in Godot.
Gamend.Signals.emit("my_game", "level_up", [user_id, 5])

# Another waits for it. Subscribe BEFORE await, not inside it —
# a signal emitted between the two would otherwise be missed.
Gamend.Signals.subscribe("my_game", "level_up")
{:ok, [user_id, level]} = Gamend.Signals.await("my_game", "level_up", 10_000)
```

`await/3` returns `{:ok, payload}` (whatever the emitter passed, unchanged)
or `{:error, :timeout}` after the given timeout (30 seconds by default). A
subscription belongs to the process that made it, so when a hook's task ends
the subscription goes with it; `Gamend.Signals.topic/2` names the underlying
PubSub topic for a plugin that wants to subscribe by hand. GDScript plugins
get the subscribe-first rule for free: the GDScript front end subscribes at
function entry for every signal the function awaits.

## Other BEAM languages (Gleam, LFE, Erlang)

Hooks are dispatched with `function_exported?/3`, so a plugin only has to
*export* the callbacks it implements; it never has to be an Elixir module. Any
language that compiles to BEAM bytecode works, with no bridge and no runtime
cost.

A Gleam plugin is an ordinary Gleam project plus a bundling step. `gleam export
erlang-shipment` already emits one directory per OTP app with a real `.app`
file; the only key it cannot express is `hooks_module`, so the bundle script
patches that in.

```gleam
// An Elixir module is the atom `Elixir.<Name>` on the BEAM, so a gamend
// context needs no shim -- only a type signature.
@external(erlang, "Elixir.Gamend.Economy", "grant")
fn economy_grant(user_id: String, currency: String, amount: Int,
                 opts: List(#(Dynamic, String))) -> Dynamic

pub fn after_user_register(user: Dynamic) -> Dynamic {
  let user_id = string_field(user, "id")
  let _ = economy_grant(user_id, "gold", 250, [#(atom("reason"), "starter")])
  atom("ok")
}
```

Hook payloads arrive as Elixir structs, which on the BEAM are maps with atom
keys, so `maps:get/2` plus a decoder reads a field out. A Gleam `Dict` *is* an
Erlang map, so anything gamend guards with `is_map/1` takes one directly.

The trade-off is the SDK: `sdk/` ships Elixir stub modules with typespecs, so
an Elixir plugin gets autocomplete, `mix gen.sdk` and Dialyzer. From another
language every context call is a hand-written `@external` declaration, and
nothing checks it until it runs.

A complete, runnable example is in
[`modules/plugins_examples/example_gleam`](https://github.com/appsinacup/gamend/tree/main/modules/plugins_examples/example_gleam).

## Gating the server's own writes

Every `before_*` hook is synchronous: the action waits for it, and `{:error, reason}` refuses the action where the hook may veto. Work that need not hold the action up goes in a task of your own: `Task.start(fn -> ... end)`, or a [background job](/docs/background-jobs) when it must not be lost.

These run for every caller, your own plugin and the admin console included, not only for a player's request:

| Hook | Receives | May change |
|---|---|---|
| `before_wallet_change/2` | the user's id, `%{"currency", "delta", "reason", "metadata"}` | `"delta"` (same sign, or 0 for nothing), `"reason"`, `"metadata"` |
| `before_inventory_change/2` | the user's id, the same with `"item"` | the same |
| `before_score_submit/2` | the leaderboard, `%{"user_id" or "label", "key", "score", "metadata"}` | `"score"`, `"metadata"` |
| `before_kv_put/2` | the key, `%{"value", "metadata", "user_id", "lobby_id"}` | `"value"`, `"metadata"` |
| `before_kv_delete/2` | the key, `%{"user_id", "lobby_id"}` | nothing: veto only |
| `before_friend_request/2` | both ids | nothing: veto only |
| `before_ban_create/1` | `%{"kind", "subject", "scope", "scope_ref_id", "expires_at", "reason", "source", "by"}` | `"expires_at"`, `"reason"` |
| `before_ban_lift/1` | the ban | nothing: veto only |

```elixir
# Double coins at the weekend, and nobody buys while under review.
@impl true
def before_wallet_change(user_id, %{"delta" => delta} = change) do
  cond do
    delta < 0 and MyGame.under_review?(user_id) -> {:error, "Your account is under review."}
    delta > 0 and MyGame.weekend?() -> {:ok, %{change | "delta" => delta * 2}}
    true -> {:ok, change}
  end
end
```

The caller gets `{:error, {:hook_rejected, reason}}`, the API answers 403 `rejected` with the reason as its message. A hook that raises or runs out of time refuses too.

- A hook that calls the function it gates runs itself again. Pass `skip_hooks: true` to `Economy.grant/4`, `spend/4`, `Inventory.grant_item/4`, `consume_item/4`, `KV.put/4` or `KV.delete/2` there.
- A write made inside a transaction or `Gamend.Lock.serialize/3` runs its hook there too, with 5 seconds. Do not query the database from it: on SQLite the caller holds the only connection.
- A quest reward refused here stays owed and is tried again. To refuse the claim itself, use `before_quest_claim/3`.
- Core's own cleanups (a closed lobby's keys, retention, a ban running out) and a guest's merge into an account do not ask.

## Every hook

105 callbacks, all optional; implement only what you need. A `before_*`
hook returns `{:ok, value}` to continue (optionally rewriting the value) or
`{:error, reason}` to reject the operation. An `after_*` hook runs once the
change is committed and its return value is ignored.

| Domain | `before_*` (may veto) | `after_*` (observe) |
|---|---|---|
| Lifecycle | `before_stop` | `after_startup` |
| Users | `before_user_delete` `before_user_register` `before_user_update` | `after_socket_connected` `after_user_deleted` `after_user_logged_in` `after_user_offline` `after_user_online` `after_user_register` `after_user_updated` `merge_user_data` |
| Lobbies | `before_lobby_create` `before_lobby_delete` `before_lobby_join` `before_lobby_kick` `before_lobby_leave` `before_lobby_state_change` `before_lobby_update` | `after_lobby_create` `after_lobby_deleted` `after_lobby_host_change` `after_lobby_join` `after_lobby_kick` `after_lobby_leave` `after_lobby_state_changed` `after_lobby_updated` |
| Parties | `before_party_create` `before_party_join` `before_party_kick` `before_party_leave` `before_party_update` | `after_party_create` `after_party_disband` `after_party_join` `after_party_kick` `after_party_leave` `after_party_updated` |
| Groups | `before_group_create` `before_group_delete` `before_group_join` `before_group_kick` `before_group_leave` `before_group_role_change` `before_group_update` | `after_group_create` `after_group_deleted` `after_group_join` `after_group_kick` `after_group_leave` `after_group_role_changed` `after_group_updated` |
| Chat | `before_chat_message` | `after_chat_message` `after_chat_message_reported` |
| Reports | `before_report_create` | `after_report_created` `after_report_resolved` |
| Friends | `before_friend_block` `before_friend_request` | — |
| Bans | `before_ban_create` `before_ban_lift` | `after_ban_created` `after_ban_lifted` |
| Quests | `before_quest_claim` | `after_quest_claimed` `after_quest_completed` |
| Matchmaking | `before_matchmaking_join` `before_matchmaking_matched` | `after_matchmaking_cancel` `after_matchmaking_join` `after_matchmaking_matched` |
| Ready checks | `before_ready_check_open` | `after_ready_check_failed` `after_ready_check_passed` |
| Tournaments | `before_tournament_leave` `before_tournament_register` `before_tournament_result` | `after_tournament_finished` `after_tournament_match_resolved` `after_tournament_register` |
| Leaderboards | `before_score_submit` | `after_score_submitted` |
| Key-value | `before_kv_delete` `before_kv_get` `before_kv_put` | — |
| Wallets | `before_wallet_change` | `after_wallet_changed` |
| Inventory | `before_inventory_change` | `after_inventory_changed` |
| Purchases | `before_purchase` | `after_purchase_fulfilled` `after_purchase_revoked` |
| Entitlements | `before_entitlement_notice` | `after_entitlement_changed` |
| Push | `before_push_send` | `after_push_sent` |

Seven more neither gate nor observe: `matchmaking_form_matches`,
`matchmaking_seat_match` and `validate_username` replace built-in logic,
`validate_password` adds to it,
`tournament_match_ready` and
`tournament_match_expired` hand a match to the game, and `on_custom_hook`
answers RPC names registered at runtime.

`before_lobby_leave`, `before_group_leave`, `before_party_leave`, `before_friend_block`, `before_user_delete` and `before_matchmaking_matched` cannot veto: they run first, so a plugin can read or record what it needs, and their answer is ignored. A player may always leave and block. `after_user_deleted` runs once the account's rows have cascaded, so what it needs to find, `before_user_delete` has to read.

Each callback's exact signature, arguments and return contract is in the
[`Gamend.Hooks` docs](https://docs.gamend.org/Gamend.Hooks.html). The
[admin runtime page](/admin/runtime) shows the same list for *your* server,
including which plugin implements what.
