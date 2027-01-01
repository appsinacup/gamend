defmodule GamendWeb.EventCodec do
  @moduledoc """
  Encodes realtime channel event payloads as protobuf for sockets connected
  with `?format=protobuf` (see `proto/gamend_realtime.proto`, the wire
  contract shared with all clients).

  `encode/3` is the single source of truth for the event → message mapping.
  Events without a mapping return `:json` and are delivered as regular JSON,
  so protobuf coverage can grow event by event without breaking clients.

  Transforms relative to the JSON payloads (documented in the proto file):
  timestamps become unix milliseconds, arbitrary JSON values (metadata, KV
  data) become JSON-encoded bytes.
  """

  require Logger

  alias Gamend.Hooks.{Declarations, KvSchemas}
  alias Gamend.Hooks.MetadataSchemas
  alias Gamend.Realtime.V1, as: PB

  require GamendWeb.ChannelTopic, as: ChannelTopic
  require GamendWeb.WebrtcEvent, as: WebrtcEvent
  require Gamend.Realtime.RealtimeEvent, as: RealtimeEvent

  @doc """
  Encodes `payload` for `event` pushed on `topic`.

  Returns `{:ok, iodata}` or `:json` when the event has no protobuf mapping.
  """
  @spec encode(String.t(), String.t(), map()) :: {:ok, iodata()} | :json
  def encode(topic, event, payload) do
    case message_for(topic_kind(topic), event, payload) do
      nil -> :json
      msg -> {:ok, Protobuf.encode_to_iodata(msg)}
    end
  rescue
    # Never let a malformed payload kill the channel; JSON is always valid.
    error ->
      Logger.warning("EventCodec failed to encode #{event}: #{Exception.message(error)}")
      :json
  end

  @doc """
  The protobuf message `event` on `topic` is sent as (`"MatchmakingFound"`),
  or nil for one sent as JSON. What the generated SDK table names
  (`mix gamend.gen.events`, `clients/events.json`).
  """
  @spec message_name(String.t(), String.t()) :: String.t() | nil
  def message_name(topic, event) do
    case message_for(topic_kind(topic), event, %{}) do
      %module{} -> module |> Module.split() |> List.last()
      nil -> nil
    end
  rescue
    _ -> nil
  end

  defp topic_kind(topic) do
    case String.split(topic, ":", parts: 2) do
      [kind, _] -> kind
      [kind] -> kind
    end
  end

  # ── Event → message mapping ────────────────────────────────────────────

  defp message_for(ChannelTopic.user(), RealtimeEvent.updated(), p), do: user(p)
  defp message_for(ChannelTopic.user(), RealtimeEvent.friend_updated(), p), do: friend_update(p)
  defp message_for(_, RealtimeEvent.kv_updated(), p), do: kv_entry(p)
  defp message_for(_, RealtimeEvent.kv_deleted(), p), do: kv_entry(p)
  defp message_for(_, RealtimeEvent.notification_created(), p), do: notification(p)

  defp message_for(_, RealtimeEvent.notifications_read(), p),
    do: %PB.NotificationsRead{ids: get(p, :ids) || [], unread_count: get(p, :unread_count) || 0}

  defp message_for(_, RealtimeEvent.chat_message_created(), p), do: chat_message(p)
  defp message_for(_, RealtimeEvent.chat_message_updated(), p), do: chat_message(p)
  defp message_for(_, RealtimeEvent.chat_message_deleted(), p), do: %PB.EntityId{id: get(p, :id)}
  # Messages that existed for these all along; only the encoder side was
  # missing, so the client decoded a binary frame the server never sent.
  defp message_for(_, RealtimeEvent.group_invite_accepted(), p), do: group_invite(p)
  defp message_for(_, RealtimeEvent.group_invite_declined(), p), do: group_invite(p)
  defp message_for(_, RealtimeEvent.group_invite_cancelled(), p), do: group_invite(p)
  defp message_for(_, RealtimeEvent.group_join_request_approved(), p), do: group_invite(p)
  defp message_for(_, RealtimeEvent.group_join_request_rejected(), p), do: group_invite(p)
  defp message_for(_, RealtimeEvent.party_invite_accepted(), p), do: party_invite(p)
  defp message_for(_, RealtimeEvent.party_invite_declined(), p), do: party_invite(p)
  defp message_for(_, RealtimeEvent.party_invite_cancelled(), p), do: party_invite(p)
  defp message_for(_, RealtimeEvent.wallet_updated(), p), do: wallet_change(p)
  defp message_for(_, RealtimeEvent.inventory_updated(), p), do: inventory_change(p)
  defp message_for(_, RealtimeEvent.purchase_updated(), p), do: purchase(p)
  defp message_for(_, RealtimeEvent.entitlement_changed(), p), do: entitlement(p)

  defp message_for(_, RealtimeEvent.chat_read(), p),
    do: %PB.ChatRead{
      chat_type: get(p, :chat_type) || "",
      chat_ref_id: get(p, :chat_ref_id) || "",
      last_read_message_id: get(p, :last_read_message_id) || ""
    }

  defp message_for(_, RealtimeEvent.chat_muted(), p), do: chat_mute(p)
  defp message_for(_, RealtimeEvent.chat_unmuted(), p), do: chat_unmute(p)
  defp message_for(_, RealtimeEvent.quest_progress(), p), do: quest_progress(p)
  defp message_for(_, RealtimeEvent.quest_completed(), p), do: quest_progress(p)
  defp message_for(_, RealtimeEvent.quest_claimed(), p), do: quest_progress(p)

  defp message_for(ChannelTopic.lobby(), RealtimeEvent.updated(), p), do: lobby(p)

  defp message_for(ChannelTopic.lobby(), event, p)
       when event in [
              RealtimeEvent.user_joined(),
              RealtimeEvent.user_left(),
              RealtimeEvent.user_kicked(),
              RealtimeEvent.user_online(),
              RealtimeEvent.user_offline()
            ],
       do: member_event(p)

  defp message_for(ChannelTopic.lobby(), RealtimeEvent.host_changed(), p),
    do: %PB.HostChanged{
      new_host_id: get(p, :new_host_id),
      display_name: get(p, :display_name) || ""
    }

  # `from`/`to` arrive as lobby state atoms and go out as strings.
  defp message_for(ChannelTopic.lobby(), RealtimeEvent.state_changed(), p),
    do: %PB.LobbyStateChanged{
      lobby_id: get(p, :lobby_id) || "",
      from: state_name(get(p, :from)),
      to: state_name(get(p, :to)),
      state_changed_at_ms: ms(p, :state_changed_at)
    }

  defp message_for(ChannelTopic.lobby(), RealtimeEvent.user_updated(), p), do: user_brief(p)

  defp message_for(kind, RealtimeEvent.member_updated(), p)
       when kind in [ChannelTopic.group(), ChannelTopic.party()],
       do: user_brief(p)

  defp message_for(ChannelTopic.lobbies(), event, p)
       when event in [RealtimeEvent.lobby_created(), RealtimeEvent.lobby_updated()],
       do: lobby(p)

  defp message_for(ChannelTopic.lobbies(), event, p)
       when event in [RealtimeEvent.lobby_deleted(), RealtimeEvent.lobby_membership_changed()],
       do: %PB.EntityId{id: get(p, :id)}

  defp message_for(ChannelTopic.group(), RealtimeEvent.updated(), p), do: group(p)

  defp message_for(ChannelTopic.group(), event, p)
       when event in [
              RealtimeEvent.member_joined(),
              RealtimeEvent.member_left(),
              RealtimeEvent.member_kicked(),
              RealtimeEvent.member_promoted(),
              RealtimeEvent.member_demoted(),
              RealtimeEvent.member_role_changed(),
              RealtimeEvent.join_request_created(),
              RealtimeEvent.join_request_cancelled(),
              RealtimeEvent.join_request_approved(),
              RealtimeEvent.join_request_rejected(),
              RealtimeEvent.member_online(),
              RealtimeEvent.member_offline()
            ],
       do: member_event(p)

  defp message_for(ChannelTopic.group(), RealtimeEvent.deleted(), p),
    do: %PB.EntityId{id: get(p, :id)}

  defp message_for(ChannelTopic.groups(), event, p)
       when event in [RealtimeEvent.group_created(), RealtimeEvent.group_updated()],
       do: group(p)

  defp message_for(ChannelTopic.groups(), RealtimeEvent.group_deleted(), p),
    do: %PB.EntityId{id: get(p, :id)}

  defp message_for(ChannelTopic.party(), RealtimeEvent.updated(), p), do: party(p)

  defp message_for(ChannelTopic.party(), event, p)
       when event in [
              RealtimeEvent.member_joined(),
              RealtimeEvent.member_left(),
              RealtimeEvent.member_online(),
              RealtimeEvent.member_offline()
            ],
       do: member_event(p)

  defp message_for(ChannelTopic.party(), RealtimeEvent.disbanded(), p),
    do: %PB.PartyRef{party_id: get(p, :party_id)}

  defp message_for(ChannelTopic.user(), event, p)
       when event in [
              RealtimeEvent.group_invite_accepted(),
              RealtimeEvent.group_invite_cancelled(),
              RealtimeEvent.group_join_request_approved(),
              RealtimeEvent.group_join_request_rejected()
            ],
       do: %PB.GroupInviteEvent{group_id: get(p, :group_id)}

  defp message_for(ChannelTopic.user(), event, p)
       when event in [
              RealtimeEvent.party_invite_accepted(),
              RealtimeEvent.party_invite_declined(),
              RealtimeEvent.party_invite_cancelled()
            ],
       do: %PB.PartyInviteEvent{party_id: get(p, :party_id), user_id: get(p, :user_id) || ""}

  defp message_for(ChannelTopic.user(), event, p)
       when event in [RealtimeEvent.tournament_updated(), RealtimeEvent.tournament_finished()],
       do: tournament_event(p)

  defp message_for(ChannelTopic.tournament(), event, p)
       when event in [RealtimeEvent.updated(), RealtimeEvent.deleted()],
       do: tournament_event(p)

  defp message_for(ChannelTopic.user(), event, p)
       when event in [
              RealtimeEvent.tournament_match_ready(),
              RealtimeEvent.tournament_match_resolved()
            ],
       do: tournament_match_event(p)

  defp message_for(ChannelTopic.tournament(), RealtimeEvent.match_resolved(), p),
    do: tournament_match_event(p)

  defp message_for(ChannelTopic.leaderboard(), event, p)
       when event in [
              RealtimeEvent.records_changed(),
              RealtimeEvent.updated(),
              RealtimeEvent.deleted()
            ],
       do: %PB.LeaderboardEvent{
         leaderboard_id: get(p, :leaderboard_id) || "",
         slug: get(p, :slug) || ""
       }

  defp message_for(ChannelTopic.quests(), RealtimeEvent.quests_changed(), _p), do: %PB.Empty{}

  defp message_for(_kind, event, p)
       when event in [
              RealtimeEvent.ready_check_started(),
              RealtimeEvent.ready_check_updated(),
              RealtimeEvent.ready_check_passed(),
              RealtimeEvent.ready_check_failed()
            ],
       do: ready_check(p)

  defp message_for(ChannelTopic.user(), "match_found", p),
    do: %PB.MatchmakingFound{
      lobby_id: get(p, :lobby_id),
      match_params: stringify_map(get(p, :match_params) || %{})
    }

  defp message_for(ChannelTopic.user(), "ticket_queued", p),
    do: %PB.MatchmakingTicketQueued{
      ticket_id: get(p, :ticket_id),
      match_params: stringify_map(get(p, :match_params) || %{}),
      queued_at_ms: get(p, :queued_at_ms) || 0,
      requeued: get(p, :requeued) == true
    }

  defp message_for(ChannelTopic.user(), "ticket_cancelled", p),
    do: %PB.MatchmakingTicketCancelled{
      ticket_id: get(p, :ticket_id),
      reason: get(p, :reason) || ""
    }

  # Plays (`Gamend.Results`), on the user and lobby channels.
  defp message_for(_kind, event, p)
       when event in [
              RealtimeEvent.result_started(),
              RealtimeEvent.result_updated(),
              RealtimeEvent.result_ended()
            ],
       do: play_result(p)

  defp message_for(_kind, RealtimeEvent.result_event(), p),
    do: %PB.PlayResultEventPushed{
      result_id: get(p, :result_id) || "",
      event: play_result_event(get(p, :event) || %{})
    }

  defp message_for(ChannelTopic.user(), RealtimeEvent.account_banned(), p),
    do: %PB.AccountBan{expires_at_ms: ms(p, :expires_at), reason: get(p, :reason) || ""}

  defp message_for(ChannelTopic.user(), event, _p)
       when event in [RealtimeEvent.account_unbanned(), WebrtcEvent.channel_closed()],
       do: %PB.Empty{}

  defp message_for(ChannelTopic.user(), event, p)
       when event in [
              RealtimeEvent.outgoing_request(),
              RealtimeEvent.incoming_request(),
              RealtimeEvent.request_cancelled(),
              RealtimeEvent.friend_accepted(),
              RealtimeEvent.friend_rejected(),
              RealtimeEvent.friend_removed(),
              RealtimeEvent.friend_blocked(),
              RealtimeEvent.friend_unblocked()
            ],
       do: %PB.Friendship{
         id: get(p, :id) || "",
         requester_id: get(p, :requester_id) || "",
         target_id: get(p, :target_id) || "",
         status: id_string(get(p, :status) || "")
       }

  # WebRTC signalling with the server, on the user channel.
  defp message_for(ChannelTopic.user(), WebrtcEvent.answer(), p),
    do: %PB.WebrtcAnswer{sdp: get(p, :sdp) || "", type: get(p, :type) || ""}

  defp message_for(ChannelTopic.user(), WebrtcEvent.ice(), p),
    do: %PB.WebrtcIce{
      candidate: get(p, :candidate) || "",
      sdpMid: get(p, :sdpMid),
      sdpMLineIndex: get(p, :sdpMLineIndex),
      usernameFragment: get(p, :usernameFragment)
    }

  defp message_for(ChannelTopic.user(), WebrtcEvent.channel_open(), p),
    do: %PB.WebrtcChannelOpen{channel: get(p, :channel) || ""}

  defp message_for(ChannelTopic.user(), WebrtcEvent.state(), p),
    do: %PB.WebrtcState{state: get(p, :state) || ""}

  # Peer-to-peer signalling, on the signaling channel.
  defp message_for(ChannelTopic.signaling(), event, p)
       when event in [RealtimeEvent.user_joined(), RealtimeEvent.user_rejoined()],
       do: %PB.SignalingPeer{
         user_id: get(p, :user_id) || "",
         role: id_string(get(p, :role) || "")
       }

  defp message_for(ChannelTopic.signaling(), RealtimeEvent.user_left(), p),
    do: %PB.SignalingPeerLeft{user_id: get(p, :user_id) || ""}

  defp message_for(ChannelTopic.signaling(), event, p)
       when event in [RealtimeEvent.offer(), RealtimeEvent.answer()],
       do: %PB.SignalingSdp{sdp: get(p, :sdp) || "", from_user_id: get(p, :from_user_id) || ""}

  defp message_for(ChannelTopic.signaling(), RealtimeEvent.ice(), p),
    do: %PB.SignalingIce{
      candidate: get(p, :candidate) || "",
      from_user_id: get(p, :from_user_id) || ""
    }

  defp message_for(ChannelTopic.signaling(), RealtimeEvent.room_closed(), p),
    do: %PB.SignalingRoomClosed{room_id: get(p, :room_id) || ""}

  defp message_for(ChannelTopic.user(), event, payload) do
    with %{^event => schema} <- Declarations.realtime_schemas(),
         true <- keys_known?(payload, schema),
         {:ok, message} <- Protobuf.JSON.from_decoded(payload, schema) do
      message
    else
      _ -> nil
    end
  end

  defp message_for(_kind, _event, _payload), do: nil

  defp play_result(p),
    do: %PB.PlayResult{
      id: get(p, :id) || "",
      user_id: get(p, :user_id) || "",
      lobby_id: get(p, :lobby_id) || "",
      kind: id_string(get(p, :kind) || ""),
      visibility: id_string(get(p, :visibility) || ""),
      status: id_string(get(p, :status) || ""),
      metadata_json: json_bytes(p, :metadata) || "",
      started_at_ms: ms(p, :started_at),
      ended_at_ms: ms(p, :ended_at)
    }

  defp play_result_event(p),
    do: %PB.PlayResultEvent{
      id: get(p, :id) || "",
      result_id: get(p, :result_id) || "",
      elapsed_ms: get(p, :elapsed_ms) || 0,
      key: get(p, :key) || "",
      value_json: json_bytes(p, :value) || "",
      metadata_json: json_bytes(p, :metadata) || ""
    }

  defp stringify_map(map) when is_map(map) do
    Map.new(map, fn {k, v} -> {to_string(k), to_string(v)} end)
  end

  # ── Message builders (absent map keys stay unset) ──────────────────────

  defp user(p) do
    {meta_json, meta_pb} = metadata(p, :user)

    %PB.User{
      id: get(p, :id),
      email: get(p, :email),
      profile_url: get(p, :profile_url),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      display_name: get(p, :display_name),
      lobby_id: get(p, :lobby_id),
      party_id: get(p, :party_id),
      is_online: get(p, :is_online),
      last_seen_at_ms: ms(p, :last_seen_at),
      linked_providers: linked_providers(get(p, :linked_providers)),
      has_password: get(p, :has_password),
      username: get(p, :username),
      card: player_card(get(p, :card))
    }
  end

  defp player_card(nil), do: nil

  defp player_card(card) do
    %PB.PlayerCard{
      title: get(card, :title) || "",
      title_class: get(card, :title_class) || "",
      badge: get(card, :badge) || "",
      mark: get(card, :mark) || ""
    }
  end

  defp friend_update(p) do
    friends = get(p, :friends) || %{}

    %PB.FriendUpdate{
      friends: Map.new(friends, fn {id, friend} -> {to_string(id), user(friend)} end)
    }
  end

  defp user_brief(p) do
    {meta_json, meta_pb} = metadata(p, :user)

    %PB.UserBrief{
      id: get(p, :id),
      display_name: get(p, :display_name),
      profile_url: get(p, :profile_url),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      is_online: get(p, :is_online),
      is_activated: get(p, :is_activated),
      last_seen_at_ms: ms(p, :last_seen_at),
      username: get(p, :username)
    }
  end

  defp member_event(p) do
    {meta_json, meta_pb} = metadata(p, :user)

    %PB.MemberEvent{
      user_id: get(p, :user_id),
      display_name: get(p, :display_name),
      id: get(p, :id),
      profile_url: get(p, :profile_url),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      is_online: get(p, :is_online),
      is_activated: get(p, :is_activated),
      last_seen_at_ms: ms(p, :last_seen_at),
      group_id: get(p, :group_id),
      role: get(p, :role),
      username: get(p, :username)
    }
  end

  defp notification(p) do
    %PB.Notification{
      id: get(p, :id),
      sender_id: get(p, :sender_id) || "",
      sender_name: get(p, :sender_name) || "",
      recipient_id: get(p, :recipient_id),
      title: get(p, :title),
      content: get(p, :content) || "",
      icon_url: get(p, :icon_url) || "",
      group: get(p, :group) || "",
      metadata_json: json_bytes(p, :metadata) || "",
      inserted_at_ms: ms(p, :inserted_at) || 0,
      read: get(p, :read) == true
    }
  end

  defp chat_message(p) do
    %PB.ChatMessage{
      id: get(p, :id),
      content: get(p, :content),
      metadata_json: json_bytes(p, :metadata) || "",
      sender_id: get(p, :sender_id) || "",
      sender_name: get(p, :sender_name) || "",
      chat_type: get(p, :chat_type),
      chat_ref_id: get(p, :chat_ref_id),
      inserted_at_ms: ms(p, :inserted_at) || 0,
      updated_at_ms: ms(p, :updated_at),
      sender_email: get(p, :sender_email)
    }
  end

  # `participants` is absent on an accept check by design — the serializer only
  # includes it for kind "ready", so a pending match keeps its roster private.
  defp ready_check(p) do
    %PB.ReadyCheckState{
      id: get(p, :id),
      kind: get(p, :kind),
      status: get(p, :status),
      lobby_id: get(p, :lobby_id) || "",
      party_id: get(p, :party_id) || "",
      deadline_at_ms: ms(p, :deadline_at) || 0,
      total: get(p, :total) || 0,
      ready_count: get(p, :ready_count) || 0,
      your_state: get(p, :your_state) || "",
      reason: get(p, :reason) || "",
      opened_by: get(p, :opened_by) || "",
      metadata_json: json_bytes(p, :metadata) || "",
      participants: Enum.map(get(p, :participants) || [], &ready_check_participant/1)
    }
  end

  defp ready_check_participant(p) do
    %PB.ReadyCheckParticipant{
      user_id: get(p, :user_id),
      display_name: get(p, :display_name) || "",
      state: get(p, :state),
      responded_at_ms: ms(p, :responded_at) || 0
    }
  end

  defp quest_progress(p) do
    %PB.QuestProgress{
      id: get(p, :id),
      user_id: get(p, :user_id),
      quest_key: get(p, :quest_key),
      period_key: get(p, :period_key),
      objective_progress: get(p, :objective_progress) || %{},
      status: get(p, :status),
      completed_at_ms: ms(p, :completed_at),
      claimed_at_ms: ms(p, :claimed_at),
      metadata_json: json_bytes(p, :metadata) || "",
      inserted_at_ms: ms(p, :inserted_at) || 0,
      updated_at_ms: ms(p, :updated_at) || 0
    }
  end

  defp lobby(p) do
    {members, has_members} = members(p)
    {meta_json, meta_pb} = metadata(p, :lobby)

    %PB.Lobby{
      id: get(p, :id),
      title: get(p, :title),
      host_id: get(p, :host_id),
      host_name: get(p, :host_name),
      hostless: get(p, :hostless),
      max_users: get(p, :max_users),
      is_hidden: get(p, :is_hidden),
      is_locked: get(p, :is_locked),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      is_passworded: get(p, :is_passworded),
      slowdown: get(p, :slowdown),
      spectator_count: get(p, :spectator_count),
      members: members,
      has_members: has_members,
      state: lobby_state(p),
      state_changed_at_ms: ms(p, :state_changed_at)
    }
  end

  # The JSON lobby payload always carries `state`; the protobuf one must too,
  # or `updated` consumers only ever learn state from a separate state_changed
  # event they may never receive (a rejoined long-playing lobby, for one).
  defp lobby_state(p) do
    case get(p, :state) do
      nil -> nil
      state -> state_name(state)
    end
  end

  defp group(p) do
    {meta_json, meta_pb} = metadata(p, :group)

    %PB.Group{
      id: get(p, :id),
      title: get(p, :title),
      description: get(p, :description),
      type: get(p, :type),
      max_members: get(p, :max_members),
      creator_id: get(p, :creator_id),
      creator_name: get(p, :creator_name),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      member_count: get(p, :member_count),
      slowdown: get(p, :slowdown),
      inserted_at_ms: ms(p, :inserted_at),
      updated_at_ms: ms(p, :updated_at),
      icon_url: get(p, :icon_url),
      slug: get(p, :slug)
    }
  end

  defp party(p) do
    {members, has_members} = members(p)
    {meta_json, meta_pb} = metadata(p, :party)

    %PB.Party{
      id: get(p, :id),
      leader_id: get(p, :leader_id),
      leader_name: get(p, :leader_name),
      max_size: get(p, :max_size),
      metadata_json: meta_json,
      metadata_pb: meta_pb,
      members: members,
      has_members: has_members,
      inserted_at_ms: ms(p, :inserted_at),
      updated_at_ms: ms(p, :updated_at)
    }
  end

  defp kv_entry(p) do
    key = get(p, :key)
    {data_json, data_pb} = kv_data(p, key)

    %PB.KvEntry{
      key: key,
      user_id: get(p, :user_id),
      lobby_id: get(p, :lobby_id),
      data_json: data_json,
      data_pb: data_pb,
      metadata_json: json_bytes(p, :metadata)
    }
  end

  # KV data encodes through the plugin-registered schema for the key when it
  # fits (same never-drop-data rule as entity metadata), otherwise JSON.
  defp kv_data(p, key) do
    if Map.has_key?(p, :data) or Map.has_key?(p, "data") do
      value = get(p, :data)

      case KvSchemas.module_for(key) do
        nil ->
          {Jason.encode!(value), nil}

        mod ->
          with true <- keys_known?(value, mod),
               {:ok, struct} <- Protobuf.JSON.from_decoded(value, mod) do
            {nil, Protobuf.encode(struct)}
          else
            _ -> {Jason.encode!(value), nil}
          end
      end
    else
      {nil, nil}
    end
  rescue
    _ -> {Jason.encode!(get(p, :data)), nil}
  end

  defp linked_providers(nil), do: nil

  defp linked_providers(lp) do
    %PB.LinkedProviders{
      google: get(lp, :google) || false,
      facebook: get(lp, :facebook) || false,
      discord: get(lp, :discord) || false,
      apple: get(lp, :apple) || false,
      steam: get(lp, :steam) || false,
      device: get(lp, :device) || false,
      github: get(lp, :github) || false
    }
  end

  defp members(p) do
    case get(p, :members) do
      nil -> {[], nil}
      members -> {Enum.map(members, &user_brief/1), true}
    end
  end

  defp wallet_change(p),
    do: %PB.WalletChange{
      currency: id_string(get(p, :currency)),
      balance: int_value(get(p, :balance)),
      delta: int_value(get(p, :delta))
    }

  defp purchase(p),
    do: %PB.Purchase{
      id: id_string(get(p, :id)),
      order_id: id_string(get(p, :order_id)),
      provider: id_string(get(p, :provider)),
      provider_transaction_id: id_string(get(p, :provider_transaction_id)),
      status: id_string(get(p, :status)),
      product_id: id_string(get(p, :product_id)),
      provider_product_id: id_string(get(p, :provider_product_id)),
      quantity: int_value(get(p, :quantity)),
      currency: id_string(get(p, :currency)),
      amount: int_value(get(p, :amount)),
      environment: id_string(get(p, :environment)),
      purchased_at_ms: ms(p, :purchased_at) || 0,
      expires_at_ms: ms(p, :expires_at) || 0,
      revoked_at_ms: ms(p, :revoked_at) || 0
    }

  defp entitlement(p),
    do: %PB.Entitlement{
      id: id_string(get(p, :id)),
      key: id_string(get(p, :key)),
      status: id_string(get(p, :status)),
      product_id: id_string(get(p, :product_id)),
      source_purchase_id: id_string(get(p, :source_purchase_id)),
      starts_at_ms: ms(p, :starts_at) || 0,
      expires_at_ms: ms(p, :expires_at) || 0,
      revoked_at_ms: ms(p, :revoked_at) || 0,
      metadata_json: json_bytes(p, :metadata) || ""
    }

  defp inventory_change(p),
    do: %PB.InventoryChange{
      item: id_string(get(p, :item)),
      quantity: int_value(get(p, :quantity)),
      delta: int_value(get(p, :delta))
    }

  defp chat_mute(p),
    do: %PB.ChatMute{
      scope: id_string(get(p, :scope)),
      scope_ref_id: id_string(get(p, :scope_ref_id)),
      expires_at_seconds: unix_seconds(get(p, :expires_at)),
      reason: id_string(get(p, :reason))
    }

  defp chat_unmute(p),
    do: %PB.ChatUnmute{
      scope: id_string(get(p, :scope)),
      scope_ref_id: id_string(get(p, :scope_ref_id))
    }

  defp int_value(value) when is_integer(value), do: value
  defp int_value(_value), do: 0

  # 0 reads as "no expiry" on the wire; protobuf has no null for an int.
  defp unix_seconds(%DateTime{} = at), do: DateTime.to_unix(at)
  defp unix_seconds(value) when is_integer(value), do: value
  defp unix_seconds(_value), do: 0

  # `group_title` is only in `group_invite_cancelled`; absent stays unset.
  defp group_invite(p),
    do: %PB.GroupInviteEvent{
      group_id: id_string(get(p, :group_id)),
      group_title: get(p, :group_title),
      user_id: get(p, :user_id),
      reason: get(p, :reason)
    }

  defp tournament_event(p),
    do: %PB.TournamentEvent{
      tournament_id: get(p, :tournament_id),
      slug: get(p, :slug) || "",
      state: get(p, :state) || "",
      entry_count: get(p, :entry_count)
    }

  defp tournament_match_event(p),
    do: %PB.TournamentMatchEvent{
      tournament_id: get(p, :tournament_id),
      slug: get(p, :slug) || "",
      match_id: get(p, :match_id),
      round: get(p, :round),
      deadline_at_ms: ms(p, :deadline_at),
      winner_entry_id: get(p, :winner_entry_id) || ""
    }

  defp party_invite(p),
    do: %PB.PartyInviteEvent{
      party_id: id_string(get(p, :party_id)),
      user_id: id_string(get(p, :user_id))
    }

  # Absent stays "" rather than "nil": protobuf has no null for a string, and
  # the client reads a blank as "not sent".
  defp id_string(nil), do: ""
  defp id_string(value), do: to_string(value)

  # ── Value helpers ──────────────────────────────────────────────────────

  # Payload maps use atom keys in-process but may arrive with string keys
  # after crossing PubSub in serialized form.
  defp get(p, key) do
    case Map.fetch(p, key) do
      {:ok, v} -> v
      :error -> Map.get(p, Atom.to_string(key))
    end
  end

  # Encodes an entity metadata field, preserving key presence. Returns
  # {metadata_json, metadata_pb}; when the game plugin registered a schema
  # for the entity and the stored map matches it, the compact protobuf form
  # is used, otherwise JSON (mismatches must never drop data).
  defp metadata(p, entity) do
    if Map.has_key?(p, :metadata) or Map.has_key?(p, "metadata") do
      map = get(p, :metadata)

      case MetadataSchemas.module_for(entity) do
        nil ->
          {Jason.encode!(map), nil}

        mod ->
          # Protobuf.JSON silently drops unknown JSON keys, so top-level keys
          # are checked explicitly: metadata that doesn't fit the schema must
          # fall back to JSON rather than lose data.
          with true <- keys_known?(map, mod),
               {:ok, struct} <- Protobuf.JSON.from_decoded(map, mod) do
            {nil, Protobuf.encode(struct)}
          else
            _ -> {Jason.encode!(map), nil}
          end
      end
    else
      {nil, nil}
    end
  rescue
    _ -> {Jason.encode!(get(p, :metadata)), nil}
  end

  defp keys_known?(map, mod) when is_map(map) do
    known =
      mod.__message_props__().field_props
      |> Map.values()
      |> Enum.flat_map(&[&1.name, &1.json_name])
      |> MapSet.new()

    Enum.all?(Map.keys(map), &MapSet.member?(known, to_string(&1)))
  end

  defp keys_known?(_map, _mod), do: false

  # JSON-encodes an arbitrary value field, preserving key presence.
  defp json_bytes(p, key) do
    if Map.has_key?(p, key) or Map.has_key?(p, Atom.to_string(key)) do
      Jason.encode!(get(p, key))
    else
      nil
    end
  end

  # Lobby states are atoms in-process and strings on the wire. The payload is
  # built by Gamend.Lobbies from the schema's own field, never from client
  # input, so there is no String.to_atom hazard in the other direction.
  defp state_name(nil), do: ""
  defp state_name(state) when is_atom(state), do: Atom.to_string(state)
  defp state_name(state) when is_binary(state), do: state
  defp state_name(state), do: to_string(state)

  # Converts a timestamp field to unix milliseconds, preserving presence.
  defp ms(p, key), do: to_ms(get(p, key))

  defp to_ms(nil), do: nil
  defp to_ms(%DateTime{} = dt), do: DateTime.to_unix(dt, :millisecond)

  defp to_ms(%NaiveDateTime{} = dt),
    do: dt |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:millisecond)

  defp to_ms(bin) when is_binary(bin) do
    case DateTime.from_iso8601(bin) do
      {:ok, dt, _offset} -> DateTime.to_unix(dt, :millisecond)
      _ -> nil
    end
  end

  defp to_ms(int) when is_integer(int), do: int
end
