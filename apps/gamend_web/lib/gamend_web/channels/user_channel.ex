defmodule GamendWeb.UserChannel do
  @moduledoc """
  Channel for sending per-user realtime updates (e.g. metadata changes).

  Topic: "user:<user_id>"
  Clients must authenticate the socket connection (JWT) and may only join topics belonging to their own user id.

  ## Online presence

  When a user joins the channel their `is_online` flag is set to `true` in the
  database and a `"friend_updated"` event is pushed to every accepted friend's
  channel.  When the last channel process for a user terminates the flag is
  reset and pushed through the same `"friend_updated"` event.

  ## Notifications

  On join the channel pushes all undeleted notifications for the user in
  chronological order (oldest-first) as individual `"notification_created"` events.
  New notifications arriving while connected are also pushed as `"notification_created"`.
  Notifications marked read, here or on another device, are pushed as
  `"notifications_read"` (`ids`, `unread_count`).

  ## Hook RPC

  Clients can call plugin hooks via `"call_hook"` push with reply:

      push("call_hook", %{plugin: "my_plugin", fn: "my_func", args: [1, 2]})
      → reply {:ok, %{data: result}} | {:error, %{error: reason}}

  This avoids the HTTP round-trip of `POST /api/v1/hooks/call` while the
  socket is connected.  The caller context (user) is injected automatically.

  ## KV RPC

  Clients can subscribe to a key/scope and receive `"kv_updated"` /
  `"kv_deleted"` pushes when that KV entry changes:

      push("kv:subscribe", %{key: "my_key", user_id: 123})
      -> reply {:ok, %{subscribed: true, ...}}

  Every row at once, as a reconnect sends them, in one message:

      push("kv:subscribe_many", %{rows: [%{key: "my_key", user_id: 123}, ...]})
      -> reply {:ok, %{rows: [%{subscribed: true, ...} | %{error: reason, ...}]}}
  """

  use GamendWeb, :channel

  require GamendWeb.WebrtcEvent, as: WebrtcEvent

  import GamendWeb.ChannelPush
  require Logger

  require Gamend.Realtime.RealtimeEvent, as: RealtimeEvent

  # The friendship events are `Gamend.Friends`' broadcasts on this topic: held
  # here so a protobuf socket gets them as `Friendship` (`handle_out/3`), where a
  # broadcast would reach it as JSON.
  intercept [
    RealtimeEvent.updated(),
    RealtimeEvent.friend_updated(),
    RealtimeEvent.outgoing_request(),
    RealtimeEvent.incoming_request(),
    RealtimeEvent.request_cancelled(),
    RealtimeEvent.friend_accepted(),
    RealtimeEvent.friend_rejected(),
    RealtimeEvent.friend_removed(),
    RealtimeEvent.friend_blocked(),
    RealtimeEvent.friend_unblocked()
  ]

  alias Gamend.Accounts
  alias Gamend.Accounts.Online
  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias Gamend.Friends
  alias Gamend.Hooks
  alias Gamend.Hooks.HookSchemas
  alias Gamend.KV
  alias Gamend.Notifications
  alias GamendWeb.ChannelEvents
  alias GamendWeb.ChannelUpdates
  alias GamendWeb.HookErrors
  alias GamendWeb.Plugs.ClientSession
  alias GamendWeb.ResultReads
  alias GamendWeb.Serializers

  require GamendWeb.ChannelError, as: ChannelError

  # WebSocket message rate limits (per user) — defaults, overridden by config

  # Separate ICE candidate budget — prevents ICE flooding from starving
  # other channel events. A typical WebRTC session sends 5–30 candidates.

  # Periodic presence refresh keeps StalePresenceSweeper from marking actively
  # connected users as offline; its interval follows the sweeper's threshold
  # (`Gamend.Accounts.Online.heartbeat_ms/0`).

  @impl true
  def join("user:" <> user_id_str, _payload, socket) do
    # This channel runs in its own process, so it stamps its own metadata;
    # the socket's connect-time call does not reach here.
    ClientSession.put_metadata(socket.assigns[:client_session_id])

    # ensure the socket has a current_scope assign created during socket connect
    current_scope = Map.get(socket.assigns, :current_scope)

    case Ecto.UUID.cast(user_id_str) do
      {:ok, user_id} ->
        case current_scope do
          %Scope{user_id: ^user_id} ->
            user = current_user(socket)
            GamendWeb.ConnectionTracker.register_user_channel(user_id)
            send(self(), {:after_join, user})
            # The server's clock, so a client that joined has it with no
            # call of its own: half the join's trip is its error.
            {:ok, %{server_now: Gamend.Time.now_ms()}, socket}

          _ ->
            Logger.warning("UserChannel: unauthorized join attempt for user=#{user_id}")
            {:error, %{reason: ChannelError.unauthorized()}}
        end

      _ ->
        {:error, %{reason: "invalid topic"}}
    end
  end

  # ── Hook RPC via channel ─────────────────────────────────────────────────────

  @impl true
  def handle_in(
        "call_hook",
        %{"plugin" => plugin, "fn" => fn_name} = payload,
        socket
      )
      when is_binary(plugin) and is_binary(fn_name) do
    with :ok <- check_ws_rate_limit(socket),
         :ok <- refuse_banned_action(socket) do
      args = Map.get(payload, "args", [])
      args = if is_list(args), do: args, else: [args]

      reserved? =
        Gamend.Hooks.internal_hooks()
        |> Enum.any?(fn atom -> to_string(atom) == fn_name end)

      if reserved? do
        {:reply, {:error, %{error: ChannelError.reserved_hook_name()}}, socket}
      else
        user = current_user(socket)

        # Typed hooks (registered <FnName>Request/<FnName>Reply schemas)
        # accept a single JSON object argument and reply with a JSON map.
        # The channel's own process too: a hook that tracks presence for the
        # caller tracks it here, so it ends with the socket. With an
        # `idempotency_key` the function runs once for it (`Gamend.Idempotency`).
        case HookSchemas.call(plugin, fn_name, {:list, args}, :map,
               caller: user,
               caller_pid: self(),
               idempotency_key: payload["idempotency_key"]
             ) do
          {:ok, res} ->
            {:reply, {:ok, %{data: res}}, socket}

          {:error, reason} when is_atom(reason) or is_binary(reason) ->
            {:reply, {:error, %{error: to_string(reason)}}, socket}

          # A crash or a tagged refusal: the same code the HTTP call answers,
          # never the inspected term (a crash's message is the server's business).
          {:error, reason} ->
            {:reply, {:error, HookErrors.reply(reason)}, socket}
        end
      end
    end
  end

  # ── KV subscriptions via channel ────────────────────────────────────────────

  # How many distinct KV scopes one socket may watch at once.
  #
  # Each subscription is a PubSub registration plus a `MapSet` member held for
  # the life of the channel, and the key is interpolated into the topic string.
  # The message rate limiter bounds how *fast* a client can subscribe, not how
  # many it accumulates, so a socket could hold tens of thousands of
  # registrations — each with a key as large as the 128 KB frame allows.
  @max_kv_subscriptions 64

  @impl true
  def handle_in("kv:subscribe", %{"key" => key} = payload, socket) when is_binary(key) do
    with :ok <- check_ws_rate_limit(socket),
         :ok <- refuse_banned_action(socket) do
      case subscribe_row(socket, payload) do
        {:ok, socket, reply} -> {:reply, {:ok, kv_reply_payload(reply, payload)}, socket}
        {:error, socket, reply} -> {:reply, {:error, kv_reply_payload(reply, payload)}, socket}
      end
    end
  end

  # Every row a client watches, in one message: what a reconnect sends, so
  # it costs one hit of the socket's limit rather than one a row. Each row
  # answers as `kv:subscribe` would, in order, under `rows`.
  @impl true
  def handle_in("kv:subscribe_many", %{"rows" => rows} = payload, socket) when is_list(rows) do
    with :ok <- check_ws_rate_limit(socket),
         :ok <- refuse_banned_action(socket) do
      if length(rows) > @max_kv_subscriptions do
        {:reply, {:error, kv_reply_payload(%{error: "too_many_rows"}, payload)}, socket}
      else
        {socket, replies} =
          Enum.reduce(rows, {socket, []}, fn row, {socket, replies} ->
            {_ok, socket, reply} = subscribe_row(socket, row)
            {socket, [reply | replies]}
          end)

        {:reply, {:ok, kv_reply_payload(%{rows: Enum.reverse(replies)}, payload)}, socket}
      end
    end
  end

  @impl true
  def handle_in("kv:subscribe_many", payload, socket) do
    with :ok <- check_ws_rate_limit(socket) do
      {:reply, {:error, kv_reply_payload(%{error: "invalid_rows"}, payload)}, socket}
    end
  end

  @impl true
  def handle_in("kv:subscribe", payload, socket) do
    with :ok <- check_ws_rate_limit(socket) do
      {:reply, {:error, kv_reply_payload(%{error: "invalid_key"}, payload)}, socket}
    end
  end

  @impl true
  def handle_in("kv:unsubscribe", %{"key" => key} = payload, socket) when is_binary(key) do
    with :ok <- check_ws_rate_limit(socket) do
      user_id = parse_optional_id(Map.get(payload, "user_id"))
      lobby_id = parse_optional_id(Map.get(payload, "lobby_id"))

      :ok = KV.unsubscribe(key, user_id: user_id, lobby_id: lobby_id)
      socket = forget_kv_subscription(socket, key, user_id, lobby_id)

      {:reply,
       {:ok,
        kv_reply_payload(
          %{unsubscribed: true, key: key, user_id: user_id, lobby_id: lobby_id},
          payload
        )}, socket}
    end
  end

  @impl true
  def handle_in("kv:unsubscribe", payload, socket) do
    with :ok <- check_ws_rate_limit(socket) do
      {:reply, {:error, kv_reply_payload(%{error: "invalid_key"}, payload)}, socket}
    end
  end

  # ── Results via channel (`GamendWeb.ResultReads`) ─────────────────────────

  @impl true
  def handle_in("results:list", payload, socket) when is_map(payload) do
    with :ok <- check_ws_rate_limit(socket) do
      user_id = socket.assigns.current_scope.user_id
      {:reply, {:ok, ResultReads.list(user_id, payload)}, socket}
    end
  end

  @impl true
  def handle_in("results:get", payload, socket) when is_map(payload) do
    with :ok <- check_ws_rate_limit(socket) do
      user_id = socket.assigns.current_scope.user_id
      {:reply, result_reply(ResultReads.get(user_id, payload["id"])), socket}
    end
  end

  @impl true
  def handle_in("results:events", payload, socket) when is_map(payload) do
    with :ok <- check_ws_rate_limit(socket) do
      user_id = socket.assigns.current_scope.user_id
      {:reply, result_reply(ResultReads.events(user_id, payload["id"], payload)), socket}
    end
  end

  # ── WebRTC signaling via channel ────────────────────────────────────────────

  @impl true
  def handle_in("webrtc:offer", %{"sdp" => _} = offer_json, socket) do
    with :ok <- check_ws_rate_limit(socket),
         :ok <- refuse_banned_action(socket),
         :ok <- check_webrtc_enabled(),
         :ok <- validate_offer(offer_json) do
      stop_existing_peer(socket)

      {:ok, peer} =
        GamendWeb.WebRTCPeer.start_link(
          user_id: socket.assigns.current_scope.user_id,
          channel_pid: self()
        )

      GamendWeb.WebRTCPeer.handle_offer(peer, offer_json)
      {:reply, {:ok, %{}}, assign(socket, :webrtc_peer, peer)}
    else
      {:error, %{error: _} = err} -> {:reply, {:error, err}, socket}
      other -> other
    end
  end

  @impl true
  def handle_in("webrtc:ice", %{"candidate" => _} = candidate_json, socket) do
    with :ok <- check_ws_rate_limit(socket),
         :ok <- refuse_banned_action(socket),
         :ok <- check_ice_rate_limit(socket),
         :ok <- validate_ice_candidate(candidate_json) do
      case Map.get(socket.assigns, :webrtc_peer) do
        nil ->
          {:reply, {:error, %{error: "no_webrtc_session"}}, socket}

        peer ->
          GamendWeb.WebRTCPeer.add_ice_candidate(peer, candidate_json)
          {:reply, {:ok, %{}}, socket}
      end
    end
  end

  @impl true
  def handle_in("webrtc:close", _payload, socket) do
    with :ok <- check_ws_rate_limit(socket) do
      case Map.get(socket.assigns, :webrtc_peer) do
        nil ->
          {:reply, {:ok, %{}}, socket}

        peer ->
          if Process.alive?(peer), do: GamendWeb.WebRTCPeer.close(peer)
          {:reply, {:ok, %{}}, assign(socket, :webrtc_peer, nil)}
      end
    end
  end

  @impl true
  def handle_in(event, _payload, socket), do: ChannelEvents.unknown(event, socket)

  # ── PubSub event forwarding ────────────────────────────────────────────────

  @impl true
  def handle_out(RealtimeEvent.updated(), payload, socket) do
    {:noreply, ChannelUpdates.push(socket, RealtimeEvent.updated(), :user, with_card(payload))}
  end

  @impl true
  def handle_out(RealtimeEvent.friend_updated(), payload, socket) do
    user_id = friend_user_id(payload)

    if is_nil(user_id) do
      {:noreply, socket}
    else
      key = to_string(user_id)
      # Presence-only broadcasts omit friendship_id; carry it over so the
      # client never sees a friend lose the field.
      payload =
        preserve_friendship_id(
          ChannelUpdates.last(socket, RealtimeEvent.friend_updated(), key),
          payload
        )

      {:noreply,
       ChannelUpdates.push(
         socket,
         RealtimeEvent.friend_updated(),
         key,
         payload,
         &%{friends: %{key => &1}}
       )}
    end
  end

  @impl true
  def handle_out(event, payload, socket) do
    push_event(socket, event, payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:after_join, %User{} = user}, socket) do
    # Online the one way every client is (`Gamend.Accounts.Online`): tracked
    # on the user's presence topic, `users.is_online` set, lobby, party and
    # groups told.
    socket =
      case Online.connected(self(), user.id) do
        {:ok, updated_user} ->
          payload = updated_user |> Accounts.serialize_user_payload() |> with_card()
          push_event(socket, RealtimeEvent.updated(), payload)
          ChannelUpdates.remember(socket, RealtimeEvent.updated(), :user, payload)

        _ ->
          payload = user |> Accounts.serialize_user_payload() |> with_card()
          push_event(socket, RealtimeEvent.updated(), payload)
          ChannelUpdates.remember(socket, RealtimeEvent.updated(), :user, payload)
      end

    # Subscribe to notifications PubSub
    Notifications.subscribe(user.id)

    # Tournament events for this user's entries (match ready/resolved etc.)
    Phoenix.PubSub.subscribe(Gamend.PubSub, "tournaments:user:#{user.id}")
    Phoenix.PubSub.subscribe(Gamend.PubSub, "matchmaking:user:#{user.id}")

    # Live wallet balance + inventory updates
    Gamend.Economy.subscribe(user.id)
    Gamend.Inventory.subscribe(user.id)

    socket = push_initial_friend_update(socket, user.id)

    # Push all existing (undeleted) notifications in chronological order
    push_existing_notifications(socket, user.id)

    # Start periodic presence refresh so the StalePresenceSweeper doesn't
    # mark this user offline while the WebSocket is still open.
    Process.send_after(self(), :refresh_presence, Online.heartbeat_ms())

    {:noreply, socket}
  end

  # ── Tournament events ───────────────────────────────────────────────────────

  @impl true
  def handle_info({:tournament_event, event, payload}, socket) do
    push_event(socket, event, payload)
    {:noreply, socket}
  end

  # ── Matchmaking events ──────────────────────────────────────────────────────

  @impl true
  # Game-defined events from Gamend.Realtime.push_to_user/3. The name is
  # validated at the push site against the plugin's realtime_events/0.
  def handle_info({:plugin_event, event, payload}, socket) do
    push_event(socket, event, payload)
    {:noreply, socket}
  end

  def handle_info({:matchmaking_event, event, payload}, socket) do
    push_event(socket, event, payload)
    {:noreply, socket}
  end

  # A matchmaking ready check has no lobby topic yet, so it fans out per user.
  def handle_info({:ready_check_event, event, check}, socket) do
    user_id = socket.assigns.current_scope.user_id
    push_event(socket, event, Serializers.serialize_ready_check(check, viewer_id: user_id))
    {:noreply, socket}
  end

  def handle_info({:wallet_updated, payload}, socket) do
    push_event(socket, RealtimeEvent.wallet_updated(), payload)
    {:noreply, socket}
  end

  def handle_info({:inventory_updated, payload}, socket) do
    push_event(socket, RealtimeEvent.inventory_updated(), payload)
    {:noreply, socket}
  end

  # A payment's effects as they land (`Gamend.Payments`), from whichever
  # device, webhook or store notification made them: the rows as the REST
  # answers them, so a client unlocks without asking again.
  def handle_info({:purchase_updated, purchase}, socket) do
    push_event(socket, RealtimeEvent.purchase_updated(), Serializers.serialize_purchase(purchase))
    {:noreply, socket}
  end

  def handle_info({:entitlement_changed, entitlement}, socket) do
    push_event(
      socket,
      RealtimeEvent.entitlement_changed(),
      Serializers.serialize_entitlement(entitlement)
    )

    {:noreply, socket}
  end

  # A result of the user's, as it is written (`Gamend.Results`).
  def handle_info({:result_started, result}, socket) do
    push_event(socket, RealtimeEvent.result_started(), result_payload(result))
    {:noreply, socket}
  end

  def handle_info({:result_updated, result}, socket) do
    push_event(socket, RealtimeEvent.result_updated(), result_payload(result))
    {:noreply, socket}
  end

  def handle_info({:result_event, %{result_id: result_id, event: event}}, socket) do
    push_event(socket, RealtimeEvent.result_event(), %{
      result_id: result_id,
      event: event_payload(event)
    })

    {:noreply, socket}
  end

  def handle_info({:result_ended, result}, socket) do
    push_event(socket, RealtimeEvent.result_ended(), result_payload(result))
    {:noreply, socket}
  end

  # ── Periodic presence refresh ───────────────────────────────────────────────

  @impl true
  def handle_info(:refresh_presence, socket) do
    Online.heartbeat(socket.assigns.current_scope.user_id)

    Process.send_after(self(), :refresh_presence, Online.heartbeat_ms())
    {:noreply, socket}
  end

  # ── KV PubSub events ────────────────────────────────────────────────────────

  @impl true
  def handle_info({:kv_updated, payload}, socket) do
    key = Map.get(payload, :key)
    user_id = Map.get(payload, :user_id)
    lobby_id = Map.get(payload, :lobby_id)

    if is_binary(key) and kv_read_allowed?(socket, key, user_id, lobby_id) do
      push_event(socket, RealtimeEvent.kv_updated(), payload)
    end

    {:noreply, socket}
  end

  @impl true
  def handle_info({:kv_deleted, payload}, socket) do
    key = Map.get(payload, :key)
    user_id = Map.get(payload, :user_id)
    lobby_id = Map.get(payload, :lobby_id)

    if is_binary(key) and kv_read_allowed?(socket, key, user_id, lobby_id) do
      push_event(socket, RealtimeEvent.kv_deleted(), payload)
    end

    {:noreply, socket}
  end

  # A computed row moved (`Gamend.KV.Computed`): read once and pushed as the
  # row it is to the client. A burst of writes says so many times over; the
  # read waits behind what is already in the mailbox, so it runs once for it.
  # A family's every part moved (`"word_pools:*"`): each part this socket
  # holds of it, in that scope, is read again.
  @impl true
  def handle_info({:kv_stale, %{key: key} = payload}, socket) when is_binary(key) do
    user_id = Map.get(payload, :user_id)
    lobby_id = Map.get(payload, :lobby_id)

    keys =
      if KV.Computed.family?(key),
        do:
          family_held(
            Map.get(socket.assigns, :kv_subscriptions, MapSet.new()),
            key,
            user_id,
            lobby_id
          ),
        else: [key]

    {:noreply, Enum.reduce(keys, socket, &kv_stale(&2, {&1, user_id, lobby_id}))}
  end

  @impl true
  def handle_info({:kv_recompute, {key, user_id, lobby_id} = scope}, socket) do
    pending = Map.get(socket.assigns, :kv_stale, MapSet.new())
    socket = assign(socket, :kv_stale, MapSet.delete(pending, scope))
    row = %{key: key, user_id: user_id, lobby_id: lobby_id}

    if kv_read_allowed?(socket, key, user_id, lobby_id) do
      case KV.get(key, user_id: user_id, lobby_id: lobby_id) do
        {:ok, %{value: value, metadata: metadata}} ->
          push_event(
            socket,
            RealtimeEvent.kv_updated(),
            Map.merge(row, %{data: value, metadata: metadata})
          )

        :error ->
          push_event(socket, RealtimeEvent.kv_deleted(), row)
      end
    end

    {:noreply, socket}
  end

  # ── Notification PubSub events ──────────────────────────────────────────────

  @impl true
  def handle_info({:notification_created, notification}, socket) do
    push_event(
      socket,
      RealtimeEvent.notification_created(),
      Serializers.serialize_notification(notification)
    )

    {:noreply, socket}
  end

  @impl true
  def handle_info({:notifications_read, payload}, socket) do
    push_event(socket, RealtimeEvent.notifications_read(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_message_created, message}, socket) do
    push_event(
      socket,
      RealtimeEvent.chat_message_created(),
      Serializers.serialize_chat_message(message)
    )

    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_message_updated, message}, socket) do
    push_event(
      socket,
      RealtimeEvent.chat_message_updated(),
      Serializers.serialize_chat_message(message)
    )

    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_message_deleted, message}, socket) do
    push_event(socket, RealtimeEvent.chat_message_deleted(), %{id: message.id})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_muted, mute}, socket) do
    push_event(socket, RealtimeEvent.chat_muted(), %{
      scope: mute.scope,
      scope_ref_id: mute.scope_ref_id || "",
      expires_at: mute.expires_at,
      reason: mute.reason || ""
    })

    {:noreply, socket}
  end

  @impl true
  def handle_info({:chat_unmuted, %{scope: scope, scope_ref_id: scope_ref_id}}, socket) do
    push_event(socket, RealtimeEvent.chat_unmuted(), %{
      scope: scope,
      scope_ref_id: scope_ref_id || ""
    })

    {:noreply, socket}
  end

  # `Gamend.Bans` tells the account; `GamendWeb.AccountBanKicks` closes the
  # socket a moment later, once this event is on its way.
  @impl true
  def handle_info({:account_banned, ban}, socket) do
    push_event(socket, RealtimeEvent.account_banned(), Serializers.serialize_account_ban(ban))
    {:noreply, socket}
  end

  @impl true
  def handle_info({:account_unbanned, _user_id}, socket) do
    push_event(socket, "account_unbanned", %{})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:group_invite_accepted, payload}, socket) do
    push_event(socket, RealtimeEvent.group_invite_accepted(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:group_invite_cancelled, payload}, socket) do
    push_event(socket, RealtimeEvent.group_invite_cancelled(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:group_join_request_approved, payload}, socket) do
    push_event(socket, RealtimeEvent.group_join_request_approved(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:group_join_request_rejected, payload}, socket) do
    push_event(socket, RealtimeEvent.group_join_request_rejected(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:group_invite_declined, payload}, socket) do
    push_event(socket, RealtimeEvent.group_invite_declined(), payload)
    {:noreply, socket}
  end

  # The reader's own devices: one that did not mark it clears its badge.
  @impl true
  def handle_info({:chat_read, payload}, socket) do
    push_event(socket, RealtimeEvent.chat_read(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:party_invite_accepted, payload}, socket) do
    push_event(socket, RealtimeEvent.party_invite_accepted(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:party_invite_declined, payload}, socket) do
    push_event(socket, RealtimeEvent.party_invite_declined(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:party_invite_cancelled, payload}, socket) do
    push_event(socket, RealtimeEvent.party_invite_cancelled(), payload)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:quest_progress, progress}, socket) do
    push_event(
      socket,
      RealtimeEvent.quest_progress(),
      Serializers.serialize_quest_progress(progress)
    )

    {:noreply, quests_moved(socket)}
  end

  @impl true
  def handle_info({:quest_completed, progress}, socket) do
    push_event(
      socket,
      RealtimeEvent.quest_completed(),
      Serializers.serialize_quest_progress(progress)
    )

    {:noreply, quests_moved(socket)}
  end

  @impl true
  def handle_info({:quest_claimed, progress}, socket) do
    push_event(
      socket,
      RealtimeEvent.quest_claimed(),
      Serializers.serialize_quest_progress(progress)
    )

    {:noreply, quests_moved(socket)}
  end

  # ── WebRTC peer messages ────────────────────────────────────────────────────

  @impl true
  def handle_info({:webrtc_answer, answer_json}, socket) do
    push_event(socket, WebrtcEvent.answer(), %{sdp: answer_json["sdp"], type: answer_json["type"]})

    {:noreply, socket}
  end

  @impl true
  def handle_info({:webrtc_ice, candidate_json}, socket) do
    push_event(socket, WebrtcEvent.ice(), candidate_json)
    {:noreply, socket}
  end

  @impl true
  def handle_info({:webrtc_channel_open, _ref, label}, socket) do
    push_event(socket, WebrtcEvent.channel_open(), %{channel: label})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:webrtc_channel_closed, _ref}, socket) do
    push_event(socket, WebrtcEvent.channel_closed(), %{})
    {:noreply, socket}
  end

  @impl true
  def handle_info({:webrtc_connection_state, conn_state}, socket) do
    push_event(socket, WebrtcEvent.state(), %{state: to_string(conn_state)})
    {:noreply, socket}
  end

  @impl true
  def handle_info(msg, socket), do: {:noreply, ChannelEvents.other_info(msg, socket)}

  @impl true
  def terminate(_reason, socket) do
    user_id = socket.assigns.current_scope.user_id

    # Clean up WebRTC peer if active
    if peer = Map.get(socket.assigns, :webrtc_peer) do
      if Process.alive?(peer), do: GamendWeb.WebRTCPeer.close(peer)
    end

    if user_id do
      # Unsubscribe from notifications
      Notifications.unsubscribe(user_id)
      Phoenix.PubSub.unsubscribe(Gamend.PubSub, "tournaments:user:#{user_id}")
      Phoenix.PubSub.unsubscribe(Gamend.PubSub, "matchmaking:user:#{user_id}")

      # Tickets cancelled and, past the last socket, offline: the one way
      # every client goes (`Gamend.Accounts.Online`).
      Online.disconnected(user_id, self())
    end

    :ok
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  # Replay only the most recent notifications on connect (oldest-first) so a
  # user with a large history doesn't generate hundreds of frames per connect;
  # older ones are fetched via the REST notifications API.
  @initial_notification_window 50

  defp push_existing_notifications(socket, user_id) do
    notifications = Notifications.list_recent_notifications(user_id, @initial_notification_window)

    Enum.each(notifications, fn notification ->
      push_event(
        socket,
        RealtimeEvent.notification_created(),
        Serializers.serialize_notification(notification)
      )
    end)
  end

  # The account with its player card, as `GET /me` sends it, in the language
  # the player reads the site in.
  defp with_card(%{id: id} = payload) do
    case Accounts.get_user(id) do
      %User{} = user ->
        card = Serializers.in_reader_locale(user, fn -> Serializers.player_card(user) end)
        Map.put(payload, :card, card)

      nil ->
        payload
    end
  end

  defp with_card(payload), do: payload

  defp push_initial_friend_update(socket, user_id) do
    friend_payloads =
      user_id
      |> Friends.list_friends_with_friendship(page: 1, page_size: 1000)
      |> Map.new(fn friendship ->
        payload = serialize_friend_update(friendship)
        {to_string(payload.user_id), payload}
      end)

    push_event(socket, RealtimeEvent.friend_updated(), %{friends: friend_payloads})

    Enum.reduce(friend_payloads, socket, fn {key, payload}, acc ->
      ChannelUpdates.remember(acc, RealtimeEvent.friend_updated(), key, payload)
    end)
  end

  defp serialize_friend_update(%{friendship_id: friendship_id, user: %User{} = user}) do
    user
    |> User.serialize_brief()
    |> Map.put(:user_id, user.id)
    |> Map.put(:friendship_id, friendship_id)
  end

  defp friend_user_id(payload) when is_map(payload) do
    Map.get(payload, :user_id) || Map.get(payload, "user_id") || Map.get(payload, :id) ||
      Map.get(payload, "id")
  end

  defp friend_user_id(_payload), do: nil

  defp preserve_friendship_id(nil, payload), do: payload

  defp preserve_friendship_id(last_payload, payload) do
    cond do
      Map.has_key?(payload, :friendship_id) or Map.has_key?(payload, "friendship_id") ->
        payload

      friendship_id =
          Map.get(last_payload, :friendship_id) || Map.get(last_payload, "friendship_id") ->
        Map.put(payload, :friendship_id, friendship_id)

      true ->
        payload
    end
  end

  defp kv_read_allowed?(socket, key, user_id, lobby_id) do
    caller = current_user(socket)

    case Hooks.internal_call(:before_kv_get, [key, %{user_id: user_id, lobby_id: lobby_id}],
           caller: caller
         ) do
      {:ok, access} -> Gamend.KV.read_allowed?(access, caller, user_id, lobby_id)
      {:error, _} -> false
    end
  end

  # The authenticated user, resolved fresh (cached) from the scope's id — never a
  # connect-time snapshot, so live state (lobby_id/party_id/online) is current.
  # nil only if the account was deleted mid-session.
  defp current_user(socket), do: Scope.user(socket.assigns.current_scope)

  defp result_reply({:ok, data}), do: {:ok, %{data: data}}
  defp result_reply({:error, reason}), do: {:error, %{error: to_string(reason)}}

  # Plain maps: the channel's JSON serializer encodes structs through their
  # Jason implementation, but a map is what every push carries.
  defp result_payload(result), do: result |> Jason.encode!() |> Jason.decode!()
  defp event_payload(event), do: event |> Jason.encode!() |> Jason.decode!()

  # The user's quest moved: their `quests` row (`GamendWeb.QuestsRow`) is read
  # again, where this socket is subscribed to it.
  defp quests_moved(socket) do
    scope = {GamendWeb.QuestsRow.key(), socket.assigns.current_scope.user_id, nil}

    if MapSet.member?(Map.get(socket.assigns, :kv_subscriptions, MapSet.new()), scope),
      do: kv_stale(socket, scope),
      else: socket
  end

  # One read of a computed row's scope waits in the mailbox, however many
  # times it is said to have moved.
  defp kv_stale(socket, scope) do
    pending = Map.get(socket.assigns, :kv_stale, MapSet.new())

    if MapSet.member?(pending, scope) do
      socket
    else
      send(self(), {:kv_recompute, scope})
      assign(socket, :kv_stale, MapSet.put(pending, scope))
    end
  end

  # One row heard: `{:ok, socket, reply}` with its value, or `{:error, socket,
  # reply}` with why not. The key goes into a PubSub topic string, so it is
  # bounded as a stored key is rather than letting a whole frame be a topic.
  defp subscribe_row(socket, %{"key" => key} = row) when is_binary(key) do
    user_id = parse_optional_id(Map.get(row, "user_id"))
    lobby_id = parse_optional_id(Map.get(row, "lobby_id"))
    scope = %{key: key, user_id: user_id, lobby_id: lobby_id}

    cond do
      byte_size(key) > Gamend.Limits.get(:max_kv_key) ->
        {:error, socket, Map.put(scope, :error, "invalid_key")}

      kv_read_allowed?(socket, key, user_id, lobby_id) ->
        case subscribe_kv_once(socket, key, user_id, lobby_id) do
          {:ok, socket} ->
            {:ok, socket, kv_subscribe_reply(key, user_id, lobby_id)}

          :full ->
            {:error, socket, Map.put(scope, :error, "too_many_subscriptions")}
        end

      true ->
        {:error, socket, Map.put(scope, :error, ChannelError.forbidden())}
    end
  end

  defp subscribe_row(socket, _row), do: {:error, socket, %{error: "invalid_key"}}

  # `Phoenix.PubSub` is a duplicate registry, so a client that asks twice for the
  # same key would be registered twice and get every `kv_updated` twice. The
  # reply is still `:ok` — asking again is not an error, it is the same
  # subscription — so a client repeating itself sees no difference. A new row
  # past `@max_kv_subscriptions` answers `:full`, so the client hears that it
  # will not be told of that row's changes rather than a silent `:ok`.
  defp subscribe_kv_once(socket, key, user_id, lobby_id) do
    scope = {key, user_id, lobby_id}
    subscribed = Map.get(socket.assigns, :kv_subscriptions, MapSet.new())

    cond do
      MapSet.member?(subscribed, scope) ->
        {:ok, socket}

      MapSet.size(subscribed) >= @max_kv_subscriptions ->
        :full

      true ->
        :ok = KV.subscribe(key, user_id: user_id, lobby_id: lobby_id)

        # A part of a computed family hears the family's moves too.
        if family = KV.Computed.family(key),
          do: :ok = KV.subscribe_family(family, user_id: user_id, lobby_id: lobby_id)

        {:ok, assign(socket, :kv_subscriptions, MapSet.put(subscribed, scope))}
    end
  end

  # A family's topic is the family key's own: it is left once the socket
  # holds neither the key nor a part of it, and joined again while it holds
  # either.
  defp forget_kv_subscription(socket, key, user_id, lobby_id) do
    subscribed =
      socket.assigns
      |> Map.get(:kv_subscriptions, MapSet.new())
      |> MapSet.delete({key, user_id, lobby_id})

    family = if KV.Computed.family?(key), do: key, else: KV.Computed.family(key)

    if family do
      opts = [user_id: user_id, lobby_id: lobby_id]

      if family_held(subscribed, family, user_id, lobby_id) == [],
        do: KV.unsubscribe_family(family, opts),
        else: KV.subscribe_family(family, opts)
    end

    assign(socket, :kv_subscriptions, subscribed)
  end

  # What `subscribed` holds of `family` in a scope: its parts, and the family
  # key itself.
  defp family_held(subscribed, family, user_id, lobby_id) do
    prefix = String.trim_trailing(family, "*")

    for {held, ^user_id, ^lobby_id} <- subscribed,
        held == family or
          (String.starts_with?(held, prefix) and KV.Computed.family(held) == family),
        do: held
  end

  defp kv_subscribe_reply(key, user_id, lobby_id) do
    reply = %{subscribed: true, key: key, user_id: user_id, lobby_id: lobby_id}

    case KV.get(key, user_id: user_id, lobby_id: lobby_id) do
      {:ok, %{value: value, metadata: metadata}} ->
        reply
        |> Map.put(:data, value)
        |> Map.put(:metadata, metadata)

      :error ->
        Map.put(reply, :missing, true)
    end
  end

  defp kv_reply_payload(reply, %{"_request_id" => request_id}) when is_binary(request_id),
    do: Map.put(reply, :_request_id, request_id)

  defp kv_reply_payload(reply, %{_request_id: request_id}) when is_binary(request_id),
    do: Map.put(reply, :_request_id, request_id)

  defp kv_reply_payload(reply, _payload), do: reply

  defp parse_optional_id(value), do: Gamend.UUIDv7.cast_or_nil(value)

  # Broadcast member_online/member_offline to the user's current lobby, party, and group channels.
  # ── WebSocket rate limiting ────────────────────────────────────────────────

  # A banned account keeps its user channel for the ban's own events; it calls
  # no hook, subscribes to no key and opens no WebRTC session.
  defp refuse_banned_action(socket) do
    case GamendWeb.UserSocket.refuse_banned(socket) do
      :ok -> :ok
      {:error, %{reason: reason}} -> {:reply, {:error, %{error: reason}}, socket}
    end
  end

  defp check_ws_rate_limit(socket) do
    if Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :enabled) do
      user_id = socket.assigns.current_scope.user_id
      limit = Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :ws_limit)
      window = Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :ws_window_ms)

      case GamendWeb.RateLimit.hit("ws:#{user_id}", window, limit) do
        {:allow, _count} ->
          :ok

        # The close stays, as a guard against a client gone wild; the reply
        # says how long to wait before joining again.
        {:deny, retry_after} ->
          Logger.warning("UserChannel: rate limit exceeded for user=#{user_id}")

          {:stop, :normal,
           {:error, %{error: ChannelError.rate_limited(), retry_after_ms: retry_after}}, socket}
      end
    else
      :ok
    end
  end

  defp check_webrtc_enabled do
    webrtc_config = Application.get_env(:gamend_web, :webrtc, [])

    if Keyword.get(webrtc_config, :enabled, true) do
      :ok
    else
      {:error, %{error: "webrtc_disabled"}}
    end
  end

  # Separate ICE candidate rate limit — prevents ICE flooding from consuming
  # the entire WS rate budget and starving other events.
  defp check_ice_rate_limit(socket) do
    if Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :enabled) do
      user_id = socket.assigns.current_scope.user_id
      limit = Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :ice_limit)
      window = Gamend.Settings.get(GamendWeb.Plugs.RateLimiter, :ice_window_ms)

      case GamendWeb.RateLimit.hit("ice:#{user_id}", window, limit) do
        {:allow, _count} ->
          :ok

        {:deny, _retry_after} ->
          Logger.warning("UserChannel: ICE rate limit exceeded for user=#{user_id}")
          {:reply, {:error, %{error: ChannelError.ice_rate_limited()}}, socket}
      end
    else
      :ok
    end
  end

  defp stop_existing_peer(socket) do
    case Map.get(socket.assigns, :webrtc_peer) do
      nil -> :ok
      peer -> if Process.alive?(peer), do: GamendWeb.WebRTCPeer.close(peer)
    end
  end

  # The channel guarded only on the *presence* of an "sdp" / "candidate" key,
  # while the decoders below it demand more: `SessionDescription.from_json/1`
  # requires a "type" from a fixed set, and `ICECandidate.from_json/1` does a
  # `Map.fetch!` for "sdpMid" and "sdpMLineIndex". The peer process then matched
  # `:ok =` on results that return error tuples for bad input.
  #
  # Because the peer is started with a link and channels do not trap exits, one
  # malformed frame took the caller's whole `user:<id>` channel down *without*
  # running `terminate/2` — skipping the matchmaking cancel, the unsubscribes
  # and the offline projection, so the player was left marked online in the
  # database with a leaked matchmaking ticket.
  @sdp_types ~w(offer answer pranswer rollback)

  defp validate_offer(%{"sdp" => sdp} = offer) when is_binary(sdp) do
    if Map.get(offer, "type") in @sdp_types do
      :ok
    else
      {:error, %{error: "invalid_sdp_type"}}
    end
  end

  defp validate_offer(_offer), do: {:error, %{error: "invalid_offer"}}

  defp validate_ice_candidate(%{"candidate" => candidate} = json) when is_binary(candidate) do
    has_mid? = is_binary(Map.get(json, "sdpMid"))
    has_index? = is_integer(Map.get(json, "sdpMLineIndex"))

    if has_mid? or has_index? do
      :ok
    else
      {:error, %{error: "invalid_ice_candidate"}}
    end
  end

  defp validate_ice_candidate(_json), do: {:error, %{error: "invalid_ice_candidate"}}
end
