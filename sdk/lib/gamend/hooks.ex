defmodule Gamend.Hooks do
  @moduledoc """
  Behaviour for Gamend hooks/callbacks.

  Implement this behaviour in your hooks module to receive lifecycle events
  from the Gamend and run custom game logic.

  ## Setup

  1. Create a module implementing this behaviour
  2. Configure it in your Gamend instance

  ## Example

      defmodule MyGame.Hooks do
        @behaviour Gamend.Hooks

        @impl true
        def after_user_register(user) do
          # Give new users starting coins
          Gamend.Accounts.update_user(user, %{
            metadata: Map.put(user.metadata || %{}, "coins", 100)
          })
        end

        @impl true
        def after_user_logged_in(user) do
          # Log login
          :ok
        end

        @impl true
        def after_user_updated(user) do
          # React to user profile changes (e.g., sync display name to external system)
          :ok
        end

        @impl true
        def before_user_register(_user, attrs) do
          # Override the generated username or veto the registration
          {:ok, attrs}
        end

        @impl true
        def before_user_update(_user, attrs) do
          # Validate or modify user update attributes before they are applied
          # Return {:ok, attrs} to allow, {:error, reason} to block
          {:ok, attrs}
        end

        # Lobby hooks
        @impl true
        def before_lobby_create(attrs) do
          # Validate or modify lobby creation attributes
          {:ok, attrs}
        end

        @impl true
        def after_lobby_create(_lobby), do: :ok

        @impl true
        def before_lobby_join(user, lobby, opts) do
          # Check if user can join (e.g., level requirements)
          {:ok, {user, lobby, opts}}
        end

        @impl true
        def before_group_create(user, attrs) do
          # Check if user can create a group (e.g., enough coins in metadata)
          coins = get_in(user.metadata, ["coins"]) || 0
          if coins >= 50 do
            {:ok, attrs}
          else
            {:error, :not_enough_coins}
          end
        end

        @impl true
        def before_group_join(user, group, opts) do
          # Check if user can join group (e.g., level requirements based on metadata)
          {:ok, {user, group, opts}}
        end

        @impl true
        def after_lobby_join(_user, _lobby), do: :ok

        @impl true
        def before_lobby_leave(user, lobby) do
          {:ok, {user, lobby}}
        end

        @impl true
        def after_lobby_leave(_user, _lobby), do: :ok

        @impl true
        def before_lobby_update(_lobby, attrs) do
          {:ok, attrs}
        end

        @impl true
        def after_lobby_updated(_lobby), do: :ok

        @impl true
        def before_lobby_delete(lobby) do
          {:ok, lobby}
        end

        @impl true
        def after_lobby_deleted(_lobby), do: :ok

        @impl true
        def before_lobby_state_change(_lobby, _from, _to), do: :ok

        @impl true
        def after_lobby_state_changed(_lobby, _from, _to), do: :ok

        @impl true
        def before_lobby_kick(host, target, lobby) do
          {:ok, {host, target, lobby}}
        end

        @impl true
        def after_lobby_kick(_host, _target, _lobby), do: :ok

        @impl true
        def after_lobby_host_change(_lobby, _new_host_id), do: :ok

        @impl true
        def before_ready_check_open(_subject, _user_ids), do: :ok

        @impl true
        def after_ready_check_passed(_check), do: :ok

        @impl true
        def after_ready_check_failed(_check, _reason, _not_ready), do: :ok

        # Custom RPC handlers - define your own functions!
        # These are called from game clients via the RPC channel.
        #
        # def give_coins(amount, opts) do
        #   caller = Keyword.get(opts, :caller)
        #   # Update user's coins...
        #   {:ok, %{new_balance: 150}}
        # end
      end

  ## Hook Types

  ### User Lifecycle Hooks

  - `after_user_register/1` - Called after a new user registers
  - `after_user_logged_in/1` - Called after a user logs in
  - `after_user_updated/1` - Called after a user is updated (fire-and-forget)
  - `validate_username/1` - Replaces the username rules for one handle (`:default` keeps core's)
  - `validate_password/1` - Adds a game's own rules for a new password to core's
  - `before_user_delete/1` - Called just before an account is deleted, while all of it can be read; it cannot stop the delete
  - `after_user_online/1` - Called after a user comes online (fire-and-forget)
  - `after_socket_connected/3` - Called for every socket of a user that opens, with its process and kind (`"socket"` or `"page"`) (fire-and-forget)
  - `after_user_offline/1` - Called after a user goes offline (fire-and-forget)

  ### Lobby Lifecycle Hooks

  Before hooks can block operations by returning `{:error, reason}`.
  After hooks are fire-and-forget.

  - `before_lobby_create/1` - Before lobby creation, receives attrs map
  - `after_lobby_create/1` - After lobby is created
  - `before_lobby_join/3` - Before user joins lobby
  - `after_lobby_join/2` - After user joins lobby
  - `before_group_create/2` - Before group creation, receives `(user, attrs)`. Return `{:ok, attrs}` to allow or `{:error, reason}` to block
  - `after_group_create/1` - After group is created (fire-and-forget)
  - `before_group_join/3` - Before user is accepted into a group (public join, invite accept, or request approval)
  - `before_group_update/2` - Before group update, receives `(group, attrs)`. Return `{:ok, attrs}` to allow or `{:error, reason}` to block
  - `after_group_updated/1` - After group is updated (fire-and-forget)
  - `after_group_join/2` - After a user joins a group (fire-and-forget), receives `(user_id, group)`
  - `after_group_leave/2` - After a user leaves a group (fire-and-forget), receives `(user_id, group_id)`
  - `after_group_deleted/1` - After a group is deleted (fire-and-forget), receives `(group)`
  - `after_group_kick/3` - After a member is kicked from a group (fire-and-forget), receives `(admin_id, target_id, group_id)`
  - `before_group_role_change/4` - Before a member is given another role, receives `(actor_id, target_id, group_id, role)`; `actor_id` is nil for the server's operator. Veto-only
  - `after_group_role_changed/4` - After a member was given another role (fire-and-forget), same arguments
  - `before_party_create/2` - Before party creation, receives `(user, attrs)`. Return `{:ok, attrs}` to allow or `{:error, reason}` to block
  - `after_party_create/1` - After party is created (fire-and-forget)
  - `before_party_update/2` - Before party update, receives `(party, attrs)`. Return `{:ok, attrs}` to allow or `{:error, reason}` to block
  - `after_party_updated/1` - After party is updated (fire-and-forget)
  - `after_party_join/2` - After a user joins a party via invite accept (fire-and-forget), receives `(user, party)`
  - `after_party_leave/2` - After a user leaves a party (fire-and-forget), receives `(user, party_id)`
  - `after_party_kick/3` - After a member is kicked from a party (fire-and-forget), receives `(target, leader, party)`
  - `after_party_disband/1` - After a party is disbanded (fire-and-forget), receives `(party)`
  - `before_quest_claim/3` - Before a player claims a completed quest, receives `(user_id, quest, progress)`. Veto-only: return `{:error, reason}` to reject, anything else allows. Skipped for auto-claim quests
  - `after_quest_completed/1` - After a quest completes (fire-and-forget), receives the progress row
  - `after_quest_claimed/1` - After a quest's rewards are claimed (fire-and-forget), receives the progress row
  - `before_chat_message/2` - Before a chat message is sent, receives `(user, attrs)`. Return `{:ok, attrs}` to allow (and optionally modify), or `{:error, reason}` to block
  - `after_chat_message/1` - After a chat message is persisted (fire-and-forget)
  - `before_lobby_leave/2` - Before user leaves lobby
  - `after_lobby_leave/2` - After user leaves lobby
  - `before_lobby_update/2` - Before lobby is updated
  - `after_lobby_updated/1` - After lobby is updated
  - `before_lobby_delete/1` - Before lobby is deleted
  - `after_lobby_deleted/1` - After lobby is deleted
  - `before_lobby_state_change/3` - Before a lobby's `state` changes, receives `(lobby, from, to)`. Veto-only: return `{:error, reason}` to reject, anything else allows. The vocabulary is yours — enforce it here (reject words you don't use)
  - `after_lobby_state_changed/3` - After a lobby's `state` changed (fire-and-forget), receives `(lobby, from, to)`
  - `before_lobby_kick/3` - Before user is kicked from lobby
  - `after_lobby_kick/3` - After user is kicked from lobby
  - `after_lobby_host_change/2` - After lobby host changes
  - `before_ready_check_open/2` - Before a ready check opens, receives `(lobby | :matchmaking, user_ids)`. Veto-only: return `{:error, reason}` to reject
  - `after_ready_check_passed/1` - Everyone answered ready (fire-and-forget), receives the check. Where you start the match: `Lobbies.transition_state(lobby, "starting")`
  - `after_ready_check_failed/3` - A check was declined, timed out or cancelled, receives `(check, reason, not_ready_participants)`. Core kicks nobody — decide here
  - `before_matchmaking_join/2` - Before a ticket is written, receives `(user, attrs)`. Rewrite the attrs or return `{:error, reason}` to refuse
  - `after_matchmaking_join/2` - After a ticket is written (fire-and-forget), receives `(user, ticket)`
  - `after_matchmaking_cancel/2` - After a user's tickets are cancelled (fire-and-forget), receives `(user_id, count)`
  - `matchmaking_form_matches/2` - Replaces the matcher for one bucket, receives `(params, tickets)`. Return ticket groups or `:default`
  - `matchmaking_seat_match/1` - Once per formed match, receives its tickets. Return a `Gamend.MatchSeating`, `:default` for core's seat, or `{:error, reason}` to put the tickets back
  - `after_matchmaking_matched/2` - After a match is seated (fire-and-forget), receives `(tickets, lobby_id)`
  - `before_matchmaking_matched/2` - A match is seated and its players cannot queue again yet, receives `(tickets, lobby_id)`. The match waits for it, up to 5 seconds; it cannot refuse
  - `before_wallet_change/2` - Before a grant or a spend, receives `(user_id, change)`. Return `{:ok, change}` to allow (another `"delta"` of the same sign included) or `{:error, reason}` to refuse
  - `before_inventory_change/2` - The same for an item stack
  - `before_score_submit/2` - Before a score is written, receives `(leaderboard, attrs)`. Return `{:ok, attrs}` or `{:error, reason}`
  - `before_kv_put/2` - Before a key is written, receives `(key, entry)`. Return `{:ok, entry}` or `{:error, reason}`
  - `before_kv_delete/2` - Before a key is deleted, receives `(key, scope)`. Veto-only
  - `before_friend_request/2` - Before a friend request, receives `(requester_id, target_id)`. Veto-only
  - `before_ban_create/1` - Before a ban or a mute, receives its attrs. Return `{:ok, attrs}` or `{:error, reason}`
  - `before_ban_lift/1` - Before a ban is lifted. Veto-only
  - `before_friend_block/2`, `before_group_leave/2`, `before_party_leave/2` - Run first; cannot refuse
  - `before_kv_get/2` - Called before a client KV `get` to return a KV access decision such as `:public`, `:owner_only`, or `:server_only`

    ## Custom RPC Functions

    Game clients can call RPCs exposed by your hooks module in two ways:

    1. **Exported functions**: any exported function in your hooks module (other
      than the callbacks above) can be called from game clients.

    2. **Dynamic functions (custom hooks)**: your `after_startup/0` callback may
      return a list of dynamic exports describing additional callable function
      names that do **not** need to exist as exported Elixir functions.
      These dynamic calls are dispatched to `on_custom_hook/2`.

      # Client calls: rpc("give_coins", {amount: 50})
      def give_coins(amount, opts) do
        caller = Keyword.get(opts, :caller)
        # Your game logic here
        {:ok, %{success: true}}
      end

  Return values:
  - `{:ok, data}` - Success, data is sent back to client
  - `{:error, reason}` - Error, reason is sent back to client
  - `:ok` - Success with no data
  """

  @typedoc "A user struct from Gamend.Accounts.User"
  @type user :: Gamend.Accounts.User.t()

  @typedoc "A lobby struct from Gamend.Lobbies.Lobby"
  @type lobby :: Gamend.Lobbies.Lobby.t()

  @typedoc "A group struct from Gamend.Groups.Group"
  @type group :: Gamend.Groups.Group.t()

  @typedoc "A party struct from Gamend.Parties.Party"
  @type party :: Gamend.Parties.Party.t()

  @typedoc "A chat message struct from Gamend.Chat.Message"
  @type message :: Gamend.Chat.Message.t()

  @typedoc "A chat report struct from Gamend.Chat.Report"
  @type report :: Gamend.Chat.Report.t()

  @typedoc "A content report struct from Gamend.Reports.Report"
  @type content_report :: Gamend.Reports.Report.t()

  @typedoc "A ban struct from Gamend.Bans.Ban"
  @type ban :: Gamend.Bans.Ban.t()

  @typedoc "Result type for before hooks"
  @type hook_result(t) :: {:ok, t} | {:error, term()}

  @typedoc "Client KV API access decision returned by `before_kv_get/2`."
  @type kv_access ::
          :public
          | :owner_only
          | :lobby_members_only
          | :owner_or_lobby_member
          | :admin_only
          | :server_only

  @type kv_access_result :: kv_access() | {:ok, kv_access()} | {:error, term()}

  @typedoc """
  A dynamic RPC export returned by `after_startup/0`.

  The minimal shape is:

      %{hook: "custom_hello"}

  Optionally, provide `:meta` for tooling / UI hints:

      %{hook: "custom_hello", meta: %{description: "...", args: [...], example_args: [...]}}

  Note: the runtime also accepts string keys (e.g. `%{"hook" => ...}`), but
  this type focuses on the atom-keyed form.
  """
  @type rpc_export :: %{
          required(:hook) => String.t(),
          optional(:meta) => map()
        }

  @typedoc """
  Options passed to hooks that accept an options map/keyword list.

  Common keys include `:user_id`, `:lobby_id`, and other domain-specific options.
  Hooks may accept either a map or keyword list for convenience.
  """
  @type kv_opts :: map() | keyword()

  # Startup/shutdown callbacks
  @callback after_startup() :: :ok | [rpc_export()]
  @callback before_stop() :: any()

  @doc """
  Handle a dynamically-exported RPC function.

  This callback is invoked when a client calls a function name that was
  registered at runtime from `after_startup/0`.

  Receives the function name and the argument list.
  """
  @callback on_custom_hook(String.t(), list()) :: any()

  # User lifecycle callbacks

  @doc """
  Called before a new user row is inserted, on every registration path
  (email, device, and all OAuth providers).

  Receives the tentative user (not yet inserted, `id` is `nil`) and the
  string-keyed registration attrs, which already contain the generated
  `"username"`. Return `{:ok, attrs}` — possibly with a different username —
  or `{:error, reason}` to abort. Core re-validates after all hooks ran: an
  invalid or taken username is replaced with a generated one so login never
  breaks; use `c:before_user_update/2` for strict checks on player-initiated
  username changes (profanity, reserved names).
  """
  @callback before_user_register(user(), attrs :: map()) :: hook_result(map())

  @doc """
  Called before a user's username, display name, avatar or metadata is
  written. Return `{:ok, attrs}`, changed or not, or `{:error, reason}` to
  refuse; the player is shown a string reason as is.

  `attrs` has string keys and only what is changing: `"username"`,
  `"display_name"`, `"profile_url"` (the new avatar's URL), `"metadata"`. A
  picture's bytes are `Gamend.Storage.get/1` of
  `Gamend.Accounts.avatar_key(user.id, url)`, which is nil for an icon; one
  refused is deleted.
  """
  @callback before_user_update(user(), attrs :: map()) :: hook_result(map())

  @doc """
  Replaces the built-in username rules for one handle.

  Receives the handle as it will be stored (NFKC-normalized, lowercased) and
  answers `:ok`, `{:error, message}` shown to the player, or `:default` to keep
  core's rules. Core still enforces length, uniqueness and the absence of
  invisible characters. The generator asks the same question, so a policy
  that refuses every `word-1234` must hand out handles in
  `c:before_user_register/2`. A hook that raises or times out counts as
  `:default`.
  """
  @callback validate_username(username :: String.t()) ::
              :ok | {:error, String.t() | atom()} | :default

  @doc """
  A game's own rules for a new password, on top of core's.

  Receives the password in plain text, once it passed core's checks (its
  length and, with `GAMEND_AUTH_PASSWORD_ASCII_ONLY`, its characters), and
  answers `:ok` or `{:error, message}` shown to the player. Asked wherever a
  password is set, never at sign-in; a form asks as the player types, so answer
  fast and change nothing. Every module is asked and the first refusal wins. A
  hook that raises or times out refuses nothing.

  Never log, store or send the password.
  """
  @callback validate_password(password :: String.t()) ::
              :ok | {:error, String.t() | atom()}
  @callback after_user_register(user()) :: any()
  @callback after_user_logged_in(user()) :: any()
  @callback after_user_updated(user()) :: any()
  @callback after_user_online(user()) :: any()
  @callback after_socket_connected(user(), pid(), String.t()) :: any()
  @callback after_user_offline(user()) :: any()
  @callback before_user_delete(user()) :: any()
  @optional_callbacks before_user_delete: 1
  @callback after_user_deleted(user()) :: any()

  # Economy lifecycle callbacks. The change map carries the user, the
  # currency/item, the new balance/quantity, and the signed delta.
  @callback after_wallet_changed(change :: map()) :: any()
  @callback after_inventory_changed(change :: map()) :: any()
  @optional_callbacks after_wallet_changed: 1, after_inventory_changed: 1

  # Payment lifecycle. A game turns a fulfilled purchase into currency or items
  # here; core has already recorded the purchase and any entitlement.
  @callback before_purchase(user(), product :: struct()) :: hook_result(term())
  @callback after_purchase_fulfilled(Gamend.Payments.Purchase.t()) :: any()
  @callback after_purchase_revoked(Gamend.Payments.Purchase.t()) :: any()
  @callback after_entitlement_changed(Gamend.Payments.Entitlement.t()) :: any()
  # Only for a grant made with `notify: true`: change what the owner is told, or
  # return `{:error, reason}` to send nothing.
  @callback before_entitlement_notice(Gamend.Payments.Entitlement.t(), notice :: map()) ::
              hook_result(map())

  @optional_callbacks before_purchase: 2,
                      after_purchase_fulfilled: 1,
                      after_purchase_revoked: 1,
                      after_entitlement_changed: 1,
                      before_entitlement_notice: 2

  @callback after_score_submitted(Gamend.Leaderboards.Record.t()) :: any()

  @optional_callbacks after_score_submitted: 1

  # Lobby lifecycle callbacks
  @callback before_lobby_create(attrs :: map()) :: hook_result(map())
  @callback after_lobby_create(lobby()) :: any()

  @callback before_lobby_join(user(), lobby(), opts :: keyword()) ::
              hook_result({user(), lobby(), keyword()})
  @callback after_lobby_join(user(), lobby()) :: any()

  @callback before_group_create(user(), map()) :: hook_result(map())
  @callback after_group_create(group()) :: any()

  @callback before_group_join(user(), group(), opts :: map()) ::
              hook_result({user(), group(), map()})

  @callback before_group_update(group(), map()) :: hook_result(map())
  @callback after_group_updated(group()) :: any()

  # Group after-hooks (fire-and-forget)
  @callback after_group_join(integer(), group()) :: any()
  @callback after_group_leave(integer(), integer()) :: any()
  @callback after_group_deleted(group()) :: any()
  @callback after_group_kick(integer(), integer(), integer()) :: any()

  @callback before_group_delete(group()) :: hook_result(group())
  @callback before_group_kick(String.t(), String.t(), String.t()) ::
              hook_result({String.t(), String.t(), String.t()})

  @doc """
  A member is about to be given another role, by a promotion, a demotion or
  `Gamend.Groups.set_member_role/4`. `role` is the new one. `actor_id` is nil
  when the server's operator does it. Return `{:error, reason}` to refuse.
  """
  @callback before_group_role_change(
              actor_id :: String.t() | nil,
              target_id :: String.t(),
              group_id :: String.t(),
              role :: String.t()
            ) :: :ok | hook_result(term())

  @doc "A member has another role; the arguments of `before_group_role_change/4`."
  @callback after_group_role_changed(
              actor_id :: String.t() | nil,
              target_id :: String.t(),
              group_id :: String.t(),
              role :: String.t()
            ) :: any()

  @optional_callbacks before_group_role_change: 4, after_group_role_changed: 4

  # Party lifecycle callbacks
  @callback before_party_create(user(), map()) :: hook_result(map())
  @callback before_party_join(user(), party()) :: hook_result({user(), party()})
  @callback before_party_kick(user(), user(), party()) ::
              hook_result({user(), user(), party()})
  @callback after_party_create(party()) :: any()

  @callback before_party_update(party(), map()) :: hook_result(map())
  @callback after_party_updated(party()) :: any()

  @callback after_party_join(user(), party()) :: any()
  @callback after_party_leave(user(), integer()) :: any()
  @callback after_party_kick(user(), user(), party()) :: any()
  @callback after_party_disband(party()) :: any()

  # Quest lifecycle callbacks. `before_quest_claim` is veto-only: return
  # `{:error, reason}` to reject the claim, anything else allows. Auto-claim
  # quests skip it. Achievements are quests of `kind: "achievement"`.
  @callback before_quest_claim(
              String.t(),
              Gamend.Quests.Quest.t(),
              Gamend.Quests.QuestProgress.t()
            ) ::
              {:ok, term()} | {:error, term()} | any()
  @callback after_quest_completed(Gamend.Quests.QuestProgress.t()) :: any()
  @callback after_quest_claimed(Gamend.Quests.QuestProgress.t()) :: any()

  # Tournament lifecycle hooks (all optional; see the Tournaments guide).
  # Match payloads are `Gamend.Tournaments.Match` structs with
  # `tournament`, `a_entry` and `b_entry` preloaded. before_* hooks veto with
  # `{:error, reason}`; any other return allows. `tournament_match_ready` is
  # where the game starts the match (create a lobby, set up a challenge, ...)
  # and `tournament_match_expired` is where it adjudicates an unresolved
  # match at its deadline via `Gamend.Tournaments.resolve_match/2`.
  @doc """
  Called before a matchmaking ticket is created.

  Receives the caller and the string-keyed attrs (`"match_params"`,
  `"min_players"`, `"max_players"`). Return the attrs — possibly rewritten, e.g.
  stamping a skill band computed from stored data — or `{:error, reason}` to
  refuse the join. This is the server's authority over the queue: without it a
  client picks its own `match_params` and can self-assign any bracket.
  """
  @callback before_matchmaking_join(user(), attrs :: map()) :: hook_result(map())
  @callback after_matchmaking_join(user(), ticket :: struct()) :: any()
  @callback after_matchmaking_cancel(user_id :: String.t(), count :: non_neg_integer()) :: any()

  @doc """
  Replaces the built-in matcher for one bucket of tickets sharing identical
  `match_params`.

  Receives the params and that bucket's queued tickets, oldest first, and
  returns the groups to seat. Return `:default` to keep the built-in FIFO
  matcher. Called once per bucket per sweep, so an O(n^2) scan here is cheap —
  it runs in-process, unlike a per-pair callback.

  Core re-checks the block list on whatever you return, so a custom matcher
  can never seat players who blocked each other.
  """
  @callback matchmaking_form_matches(params :: map(), tickets :: [struct()]) ::
              [[struct()]] | :default

  @doc """
  Answers once per formed match: where it sits and whether its players are
  asked first. Build the answer with `Gamend.MatchSeating`, return `:default`
  for core's seat, or `{:error, reason}` to put the tickets back in the queue.

  Only answer here: core seats the players and checks seats and blocks. It
  has 5 seconds, and a failure puts the tickets back too.
  """
  @callback matchmaking_seat_match(tickets :: [struct()]) ::
              Gamend.MatchSeating.t() | :default | {:error, term()}
  @callback after_matchmaking_matched(tickets :: [struct()], lobby_id :: String.t()) :: any()

  @callback before_tournament_register(user(), tournament :: struct()) :: hook_result(term())
  @callback after_tournament_register(user(), tournament :: struct()) :: any()
  @callback before_tournament_leave(user(), tournament :: struct()) :: hook_result(term())
  @callback tournament_match_ready(match :: struct()) :: any()
  @callback tournament_match_expired(match :: struct()) :: any()
  @callback before_tournament_result(match :: struct(), winner :: term()) :: hook_result(term())
  @callback after_tournament_match_resolved(match :: struct()) :: any()
  @callback after_tournament_finished(tournament :: struct(), standings :: map()) :: any()
  @optional_callbacks before_matchmaking_join: 2,
                      after_matchmaking_join: 2,
                      after_matchmaking_cancel: 2,
                      matchmaking_form_matches: 2,
                      matchmaking_seat_match: 1,
                      after_matchmaking_matched: 2,
                      before_tournament_register: 2,
                      after_tournament_register: 2,
                      before_tournament_leave: 2,
                      tournament_match_ready: 1,
                      tournament_match_expired: 1,
                      before_tournament_result: 2,
                      after_tournament_match_resolved: 1,
                      after_tournament_finished: 2

  # ── Gates on the server's own writes ─────────────────────────────────────
  #
  # Synchronous: the write waits for the answer, and `{:error, reason}` refuses
  # it (`{:error, {:hook_rejected, reason}}` to the caller). A hook that calls
  # the function it gates runs itself again: pass `skip_hooks: true` there.

  @doc """
  Before a wallet changes: every `Gamend.Economy.grant/4` and `spend/4`.

  `change` has string keys: `"currency"`, `"delta"` (negative for a spend),
  `"reason"` and `"metadata"`. Return it with another `"delta"` of the same sign
  (0 changes nothing), `"reason"` or `"metadata"`, or `{:error, reason}` to
  refuse. Not run for a replayed idempotency key or a guest merge. Inside the
  caller's transaction it has 5 seconds and must not query: on SQLite the
  caller holds the only connection.
  """
  @callback before_wallet_change(user_id :: String.t(), change :: map()) :: hook_result(map())

  @doc """
  Before an item stack changes: `Gamend.Inventory.grant_item/4` and
  `consume_item/4`. As `before_wallet_change/2`, with `"item"` in place of
  `"currency"`.
  """
  @callback before_inventory_change(user_id :: String.t(), change :: map()) :: hook_result(map())

  @doc """
  Before a score is written to a board that is open. `attrs` has string keys:
  `"user_id"` or `"label"`, `"key"`, `"score"` and `"metadata"`. Return it with
  another `"score"` or `"metadata"`, or `{:error, reason}` to refuse.
  """
  @callback before_score_submit(Gamend.Leaderboards.Leaderboard.t(), attrs :: map()) ::
              hook_result(map())

  @doc """
  Before `Gamend.KV` writes a key (`put`, `create_entry`, `update_entry`), for
  server code and the admin alike. `entry` has string keys: `"value"`,
  `"metadata"`, `"user_id"` and `"lobby_id"`. Return it with another `"value"`
  or `"metadata"`, or `{:error, reason}` to refuse. The transaction rule of
  `before_wallet_change/2` applies.
  """
  @callback before_kv_put(key :: String.t(), entry :: map()) :: hook_result(map())

  @doc """
  Before `Gamend.KV` deletes one key; `scope` has `"user_id"` and `"lobby_id"`.
  Veto-only. Core's own cleanups (a closed lobby, retention) do not ask.
  """
  @callback before_kv_delete(key :: String.t(), scope :: map()) ::
              {:ok, term()} | {:error, term()} | any()

  @doc """
  Before a friend request is made. Veto-only. Asked on every call, one that
  repeats a request or accepts the other player's included.
  """
  @callback before_friend_request(requester_id :: String.t(), target_id :: String.t()) ::
              {:ok, term()} | {:error, term()} | any()

  @doc """
  Before a ban or a chat mute is placed, by anyone: an admin, a room, a plugin,
  the rate limiter. `attrs` has string keys: `"kind"`, `"subject"`, `"scope"`,
  `"scope_ref_id"`, `"expires_at"`, `"reason"`, `"source"` and `"by"`. Return it
  with another `"expires_at"` or `"reason"`, or `{:error, reason}` to refuse.
  """
  @callback before_ban_create(attrs :: map()) :: hook_result(map())

  @doc """
  Before a ban in force is lifted. Veto-only. Not asked when a ban runs out or
  a new one replaces it.
  """
  @callback before_ban_lift(ban()) :: {:ok, term()} | {:error, term()} | any()

  # These run first and cannot refuse: a player may always block and leave.
  @callback before_friend_block(blocker_id :: String.t(), blocked_id :: String.t()) :: any()
  @callback before_group_leave(user_id :: String.t(), group_id :: String.t()) :: any()
  @callback before_party_leave(user(), party()) :: any()

  @doc """
  A match is seated and its players cannot queue again yet: the place to record
  who played with whom. The match waits for it, up to 5 seconds, then
  `match_found` is sent. Cannot refuse (`matchmaking_seat_match/1` can); a
  failure is logged and the match goes on. A lobby deleted meanwhile ends the
  match after this ran: its players go back to the queue.
  """
  @callback before_matchmaking_matched(tickets :: [struct()], lobby_id :: String.t()) ::
              any()

  @optional_callbacks before_wallet_change: 2,
                      before_inventory_change: 2,
                      before_score_submit: 2,
                      before_kv_put: 2,
                      before_kv_delete: 2,
                      before_friend_request: 2,
                      before_ban_create: 1,
                      before_ban_lift: 1,
                      before_friend_block: 2,
                      before_group_leave: 2,
                      before_party_leave: 2,
                      before_matchmaking_matched: 2

  @callback before_chat_message(user(), attrs :: map()) :: hook_result(map())
  @callback after_chat_message(message()) :: any()

  @doc """
  Called after a chat message is reported, by a player or by the word filter
  (in which case `report.reporter_id` is nil). Fire-and-forget: the report is
  already in the queue. Use it to tally strikes or notify moderators.
  """
  @callback after_chat_message_reported(report()) :: any()

  @doc """
  Called before a content report (`Gamend.Reports`: a page, a word, anything a
  report kind covers) is filed, with the attrs about to be inserted (string
  keys: kind, topic, subject_ref, subject, data, description, email,
  user_id…). Return `{:ok, attrs}` to file it, changed or not, or
  `{:error, reason}` to refuse it.
  """
  @callback before_report_create(map()) :: {:ok, map()} | {:error, term()}

  @doc "Called after a content report is filed. Fire-and-forget."
  @callback after_report_created(content_report()) :: any()

  @doc """
  Called each time an open content report is closed (fixed, wontfix,
  duplicate; actioned or dismissed for one about a player). A report reopened and closed again calls it again, so a reward
  paid here needs an idempotency key on the report id. Fire-and-forget.
  """
  @callback after_report_resolved(content_report()) :: any()

  @doc """
  Called after a ban (`Gamend.Bans`) is placed on an IP address, an account or
  a chat sender (a mute, `kind: :chat`, by an admin, a room's own authority or
  a plugin). Fire-and-forget: the ban is already in force.
  """
  @callback after_ban_created(ban()) :: any()

  @doc """
  Called once for every ban that ends: lifted (`lifted_at` set), replaced by a
  new ban on the same target (`lifted_at` set; `after_ban_created/1` follows for
  the new one) or expired (`lifted_at` nil). Fire-and-forget.
  """
  @callback after_ban_lifted(ban()) :: any()

  @doc """
  Called when a guest (an account with no email and no provider) signs in to
  an account they already have, before the guest account is deleted: merge
  what you keep for the guest into the account, never overwriting the
  account's. Delete a guest KV key once you have merged it; core then moves
  every guest key the account lacks and merges wallets, items, leaderboards
  and quest progress. Synchronous, up to 30 seconds.
  """
  @callback merge_user_data(guest :: user(), user :: user()) :: any()

  @callback before_push_send(user_id :: String.t(), message :: map()) :: hook_result(map())
  @callback after_push_sent(user_id :: String.t(), message :: map(), result :: map()) :: any()

  @callback before_lobby_leave(user(), lobby()) :: hook_result({user(), lobby()})
  @callback after_lobby_leave(user(), lobby()) :: any()

  @callback before_lobby_update(lobby(), attrs :: map()) :: hook_result(map())
  @callback after_lobby_updated(lobby()) :: any()

  @callback before_lobby_delete(lobby()) :: hook_result(lobby())
  @callback after_lobby_deleted(lobby()) :: any()

  # Lobby lifecycle state. Core only ever sets "created" and accepts any sane
  # word; the vocabulary and its ordering are the game's, enforced right here.
  # Veto-only: the return never rewrites the args.
  @callback before_lobby_state_change(lobby(), String.t(), String.t()) ::
              {:ok, term()} | {:error, term()} | any()
  @callback after_lobby_state_changed(lobby(), String.t(), String.t()) :: any()

  @callback before_lobby_kick(host :: user(), target :: user(), lobby()) ::
              hook_result({user(), user(), lobby()})
  @callback after_lobby_kick(host :: user(), target :: user(), lobby()) :: any()

  # Ready checks. `after_ready_check_passed` is the "everyone answered yes"
  # callback; `after_ready_check_failed` gets the participants who did not —
  # core kicks nobody, so what that costs them is the game's call.
  @callback before_ready_check_open(lobby() | :matchmaking, [String.t()]) ::
              {:ok, term()} | {:error, term()} | any()
  @callback after_ready_check_passed(map()) :: any()
  @callback after_ready_check_failed(map(), String.t(), [map()]) :: any()

  @optional_callbacks before_group_create: 2,
                      after_group_create: 1,
                      before_group_join: 3,
                      before_group_update: 2,
                      after_group_updated: 1,
                      before_user_update: 2,
                      validate_username: 1,
                      validate_password: 1,
                      after_group_join: 2,
                      after_group_leave: 2,
                      after_group_deleted: 1,
                      after_group_kick: 3,
                      before_party_create: 2,
                      after_party_create: 1,
                      before_party_update: 2,
                      after_party_updated: 1,
                      after_party_join: 2,
                      after_party_leave: 2,
                      after_party_kick: 3,
                      after_party_disband: 1,
                      before_quest_claim: 3,
                      after_quest_completed: 1,
                      after_quest_claimed: 1,
                      before_chat_message: 2,
                      after_chat_message: 1,
                      after_chat_message_reported: 1,
                      after_ban_created: 1,
                      after_ban_lifted: 1,
                      merge_user_data: 2,
                      before_report_create: 1,
                      after_report_created: 1,
                      after_report_resolved: 1,
                      before_push_send: 2,
                      after_push_sent: 3,
                      before_ready_check_open: 2,
                      after_ready_check_passed: 1,
                      after_ready_check_failed: 3

  @doc """
  Called before a KV `get/2` is performed. Implementations should return
  one of these client KV API access decisions:

  - `:public` — any authenticated client can read.
  - `:owner_only` — only the caller matching the requested `user_id` can read.
  - `:lobby_members_only` — only callers in the requested `lobby_id` can read.
  - `:owner_or_lobby_member` — caller may match either requested `user_id` or `lobby_id`.
  - `:admin_only` — only admins can read through the client KV API.
  - `:server_only` — no client KV reads.

  Server-side `Gamend.KV.get/2` calls are unaffected.

  Receives the `key` and an `opts` map/keyword (see `t:kv_opts/0`). Return
  either the bare atom (e.g. `:public`) or `{:ok, :public}`; return `{:error, reason}`
  to block the read.
  """
  @callback before_kv_get(String.t(), kv_opts()) :: kv_access_result()

  @callback after_lobby_host_change(lobby(), new_host_id :: integer()) :: any()

  @doc """
  Use this macro to get default implementations for all callbacks.

  This allows you to only implement the callbacks you need.

  ## Example

      defmodule MyGame.Hooks do
        use Gamend.Hooks

        @impl true
        def after_user_register(user) do
          # Only implement what you need
          :ok
        end
      end
  """

  # The defaults are `Gamend.Hooks.Defaults` (hooks/defaults.ex), generated by
  # `mix gen.sdk` from the engine's own copy, so a plugin gets the same defaults
  # whether Mix builds it against this SDK or the engine builds it in-process.
  defmacro __using__(_opts), do: Gamend.Hooks.Defaults.quoted()

  @doc """
  Returns the raw caller value for the current hook invocation.

  When Gamend executes a hook function, it may inject a `:caller` into the
  hook task's process dictionary. This helper fetches that raw value.
  """
  @spec caller() :: any() | nil
  def caller do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %Gamend.Accounts.User{
          id: 0,
          email: "",
          display_name: nil,
          profile_url: nil,
          metadata: %{},
          is_admin: false,
          is_online: false,
          last_seen_at: nil,
          lobby_id: nil,
          party_id: nil,
          inserted_at: ~U[1970-01-01 00:00:00Z],
          updated_at: ~U[1970-01-01 00:00:00Z]
        }

      _ ->
        raise "#{__MODULE__}.caller/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc """
  The process the caller asked from, when their transport has one that lives
  as long as they are connected: the user socket's channel process for a
  `call_hook` over the socket. nil over HTTP. A hook that tracks presence for
  the caller (`Gamend.Presence.track/4`) tracks it on this process, so it ends
  with the socket.
  """
  @spec caller_pid() :: pid() | nil
  def caller_pid do
    Process.get(:gamend_hook_caller_pid)
  end

  @doc """
  The idempotency key of the client's call, when it sent one with its
  `call_hook`: a string unique to the caller, the function and the client's
  key together. nil when the client sent none.

  The function itself needs nothing from it: a call with a key runs once, and
  a retry gets the first reply. It is here for a write that must hold even if
  the server stops mid-call, which the ledgers key by their own
  `:idempotency_key`:

      Gamend.Economy.grant(user.id, "coins", 50,
        idempotency_key: "level_reward:\#{Gamend.Hooks.idempotency_key()}"
      )

  It is not the client's own string: two players who send the same key get
  different values here, so one can never take another's.
  """
  @spec idempotency_key() :: String.t() | nil
  def idempotency_key do
    Process.get(:gamend_hook_idempotency_key)
  end

  @doc """
  Returns the caller's numeric id when available.

  If the caller is a `Gamend.Accounts.User` struct, returns its `id`.
  If the caller is a map, returns `:id` or `"id"`.
  If the caller is already an integer, returns it.
  Otherwise returns `nil`.
  """
  @spec caller_id() :: integer() | nil
  def caller_id do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder -> 0
      _ -> raise "#{__MODULE__}.caller_id/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc """
  Returns the user struct for the current caller when available.

  This is a convenience wrapper over `caller/0` that returns a user struct when
  the caller is already a `%Gamend.Accounts.User{}`.

  In the full Gamend application this may also resolve ids/maps via the DB.
  In the SDK it only returns the struct when it is already present.
  """
  @spec caller_user() :: Gamend.Accounts.User.t() | nil
  def caller_user do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %Gamend.Accounts.User{
          id: 0,
          email: "",
          display_name: nil,
          profile_url: nil,
          metadata: %{},
          is_admin: false,
          is_online: false,
          last_seen_at: nil,
          # Both branches, so a plugin's clause for either is reachable.
          lobby_id: Enum.random([nil, ""]),
          party_id: Enum.random([nil, ""]),
          inserted_at: ~U[1970-01-01 00:00:00Z],
          updated_at: ~U[1970-01-01 00:00:00Z]
        }

      _ ->
        raise "#{__MODULE__}.caller_user/0 is a stub - only available at runtime on Gamend"
    end
  end
end
