defmodule Gamend.Realtime.V1.LinkedProviders do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.LinkedProviders",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :google, 1, type: :bool
  field :facebook, 2, type: :bool
  field :discord, 3, type: :bool
  field :apple, 4, type: :bool
  field :steam, 5, type: :bool
  field :device, 6, type: :bool
  field :github, 7, type: :bool
end

defmodule Gamend.Realtime.V1.PlayerCard do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PlayerCard",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :title, 1, type: :string
  field :title_class, 2, type: :string, json_name: "titleClass"
  field :badge, 3, type: :string
  field :mark, 4, type: :string
end

defmodule Gamend.Realtime.V1.User do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.User",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, proto3_optional: true, type: :string
  field :email, 2, proto3_optional: true, type: :string
  field :profile_url, 3, proto3_optional: true, type: :string, json_name: "profileUrl"
  field :metadata_json, 4, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :display_name, 5, proto3_optional: true, type: :string, json_name: "displayName"
  field :lobby_id, 6, proto3_optional: true, type: :string, json_name: "lobbyId"
  field :party_id, 7, proto3_optional: true, type: :string, json_name: "partyId"
  field :is_online, 8, proto3_optional: true, type: :bool, json_name: "isOnline"
  field :last_seen_at_ms, 9, proto3_optional: true, type: :int64, json_name: "lastSeenAtMs"

  field :linked_providers, 10,
    proto3_optional: true,
    type: Gamend.Realtime.V1.LinkedProviders,
    json_name: "linkedProviders"

  field :has_password, 11, proto3_optional: true, type: :bool, json_name: "hasPassword"
  field :metadata_pb, 12, proto3_optional: true, type: :bytes, json_name: "metadataPb"
  field :username, 13, proto3_optional: true, type: :string
  field :card, 14, proto3_optional: true, type: Gamend.Realtime.V1.PlayerCard
end

defmodule Gamend.Realtime.V1.FriendUpdate.FriendsEntry do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.FriendUpdate.FriendsEntry",
    map: true,
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :key, 1, type: :string
  field :value, 2, type: Gamend.Realtime.V1.User
end

defmodule Gamend.Realtime.V1.FriendUpdate do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.FriendUpdate",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :friends, 1, repeated: true, type: Gamend.Realtime.V1.FriendUpdate.FriendsEntry, map: true
end

defmodule Gamend.Realtime.V1.UserBrief do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.UserBrief",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, proto3_optional: true, type: :string
  field :display_name, 2, proto3_optional: true, type: :string, json_name: "displayName"
  field :profile_url, 3, proto3_optional: true, type: :string, json_name: "profileUrl"
  field :metadata_json, 4, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :is_online, 5, proto3_optional: true, type: :bool, json_name: "isOnline"
  field :is_activated, 6, proto3_optional: true, type: :bool, json_name: "isActivated"
  field :last_seen_at_ms, 7, proto3_optional: true, type: :int64, json_name: "lastSeenAtMs"
  field :metadata_pb, 8, proto3_optional: true, type: :bytes, json_name: "metadataPb"
  field :username, 9, proto3_optional: true, type: :string
end

defmodule Gamend.Realtime.V1.Notification do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Notification",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :sender_id, 2, type: :string, json_name: "senderId"
  field :sender_name, 3, type: :string, json_name: "senderName"
  field :recipient_id, 4, type: :string, json_name: "recipientId"
  field :title, 5, type: :string
  field :content, 6, type: :string
  field :metadata_json, 7, type: :bytes, json_name: "metadataJson"
  field :inserted_at_ms, 8, type: :int64, json_name: "insertedAtMs"
  field :icon_url, 9, type: :string, json_name: "iconUrl"
  field :group, 10, type: :string
  field :read, 11, type: :bool
end

defmodule Gamend.Realtime.V1.NotificationsRead do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.NotificationsRead",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :ids, 1, repeated: true, type: :string
  field :unread_count, 2, type: :int64, json_name: "unreadCount"
end

defmodule Gamend.Realtime.V1.ChatMessage do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ChatMessage",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :content, 2, type: :string
  field :metadata_json, 3, type: :bytes, json_name: "metadataJson"
  field :sender_id, 4, type: :string, json_name: "senderId"
  field :sender_name, 5, type: :string, json_name: "senderName"
  field :chat_type, 6, type: :string, json_name: "chatType"
  field :chat_ref_id, 7, type: :string, json_name: "chatRefId"
  field :inserted_at_ms, 8, type: :int64, json_name: "insertedAtMs"
  field :updated_at_ms, 9, proto3_optional: true, type: :int64, json_name: "updatedAtMs"
  field :sender_email, 10, proto3_optional: true, type: :string, json_name: "senderEmail"
end

defmodule Gamend.Realtime.V1.QuestProgress.ObjectiveProgressEntry do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.QuestProgress.ObjectiveProgressEntry",
    map: true,
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :key, 1, type: :string
  field :value, 2, type: :int64
end

defmodule Gamend.Realtime.V1.QuestProgress do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.QuestProgress",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :user_id, 2, type: :string, json_name: "userId"
  field :quest_key, 3, type: :string, json_name: "questKey"
  field :period_key, 4, type: :string, json_name: "periodKey"

  field :objective_progress, 5,
    repeated: true,
    type: Gamend.Realtime.V1.QuestProgress.ObjectiveProgressEntry,
    json_name: "objectiveProgress",
    map: true

  field :status, 6, type: :string
  field :completed_at_ms, 7, proto3_optional: true, type: :int64, json_name: "completedAtMs"
  field :claimed_at_ms, 8, proto3_optional: true, type: :int64, json_name: "claimedAtMs"
  field :metadata_json, 9, type: :bytes, json_name: "metadataJson"
  field :inserted_at_ms, 10, type: :int64, json_name: "insertedAtMs"
  field :updated_at_ms, 11, type: :int64, json_name: "updatedAtMs"
end

defmodule Gamend.Realtime.V1.Lobby do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Lobby",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, proto3_optional: true, type: :string
  field :title, 2, proto3_optional: true, type: :string
  field :host_id, 3, proto3_optional: true, type: :string, json_name: "hostId"
  field :host_name, 4, proto3_optional: true, type: :string, json_name: "hostName"
  field :hostless, 5, proto3_optional: true, type: :bool
  field :max_users, 6, proto3_optional: true, type: :int32, json_name: "maxUsers"
  field :is_hidden, 7, proto3_optional: true, type: :bool, json_name: "isHidden"
  field :is_locked, 8, proto3_optional: true, type: :bool, json_name: "isLocked"
  field :metadata_json, 9, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :is_passworded, 10, proto3_optional: true, type: :bool, json_name: "isPassworded"
  field :slowdown, 11, proto3_optional: true, type: :int32
  field :spectator_count, 12, proto3_optional: true, type: :int32, json_name: "spectatorCount"
  field :members, 13, repeated: true, type: Gamend.Realtime.V1.UserBrief
  field :has_members, 14, proto3_optional: true, type: :bool, json_name: "hasMembers"
  field :metadata_pb, 15, proto3_optional: true, type: :bytes, json_name: "metadataPb"
  field :state, 16, proto3_optional: true, type: :string

  field :state_changed_at_ms, 17,
    proto3_optional: true,
    type: :int64,
    json_name: "stateChangedAtMs"
end

defmodule Gamend.Realtime.V1.Group do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Group",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, proto3_optional: true, type: :string
  field :title, 2, proto3_optional: true, type: :string
  field :description, 3, proto3_optional: true, type: :string
  field :type, 4, proto3_optional: true, type: :string
  field :max_members, 5, proto3_optional: true, type: :int32, json_name: "maxMembers"
  field :creator_id, 6, proto3_optional: true, type: :string, json_name: "creatorId"
  field :creator_name, 7, proto3_optional: true, type: :string, json_name: "creatorName"
  field :metadata_json, 8, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :member_count, 9, proto3_optional: true, type: :int32, json_name: "memberCount"
  field :slowdown, 10, proto3_optional: true, type: :int32
  field :inserted_at_ms, 11, proto3_optional: true, type: :int64, json_name: "insertedAtMs"
  field :updated_at_ms, 12, proto3_optional: true, type: :int64, json_name: "updatedAtMs"
  field :metadata_pb, 13, proto3_optional: true, type: :bytes, json_name: "metadataPb"
  field :icon_url, 14, proto3_optional: true, type: :string, json_name: "iconUrl"
  field :slug, 15, proto3_optional: true, type: :string
end

defmodule Gamend.Realtime.V1.Party do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Party",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, proto3_optional: true, type: :string
  field :leader_id, 2, proto3_optional: true, type: :string, json_name: "leaderId"
  field :leader_name, 3, proto3_optional: true, type: :string, json_name: "leaderName"
  field :max_size, 4, proto3_optional: true, type: :int32, json_name: "maxSize"
  field :metadata_json, 5, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :members, 6, repeated: true, type: Gamend.Realtime.V1.UserBrief
  field :has_members, 7, proto3_optional: true, type: :bool, json_name: "hasMembers"
  field :inserted_at_ms, 8, proto3_optional: true, type: :int64, json_name: "insertedAtMs"
  field :updated_at_ms, 9, proto3_optional: true, type: :int64, json_name: "updatedAtMs"
  field :metadata_pb, 10, proto3_optional: true, type: :bytes, json_name: "metadataPb"
end

defmodule Gamend.Realtime.V1.MemberEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MemberEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :user_id, 1, type: :string, json_name: "userId"
  field :display_name, 2, proto3_optional: true, type: :string, json_name: "displayName"
  field :id, 3, proto3_optional: true, type: :string
  field :profile_url, 4, proto3_optional: true, type: :string, json_name: "profileUrl"
  field :metadata_json, 5, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :is_online, 6, proto3_optional: true, type: :bool, json_name: "isOnline"
  field :is_activated, 7, proto3_optional: true, type: :bool, json_name: "isActivated"
  field :last_seen_at_ms, 8, proto3_optional: true, type: :int64, json_name: "lastSeenAtMs"
  field :group_id, 9, proto3_optional: true, type: :string, json_name: "groupId"
  field :metadata_pb, 10, proto3_optional: true, type: :bytes, json_name: "metadataPb"
  field :username, 11, proto3_optional: true, type: :string
  field :role, 12, proto3_optional: true, type: :string
end

defmodule Gamend.Realtime.V1.EntityId do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.EntityId",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
end

defmodule Gamend.Realtime.V1.PartyRef do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PartyRef",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :party_id, 1, type: :string, json_name: "partyId"
end

defmodule Gamend.Realtime.V1.HostChanged do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.HostChanged",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :new_host_id, 1, type: :string, json_name: "newHostId"
  field :display_name, 2, type: :string, json_name: "displayName"
end

defmodule Gamend.Realtime.V1.LobbyStateChanged do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.LobbyStateChanged",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :lobby_id, 1, type: :string, json_name: "lobbyId"
  field :from, 2, type: :string
  field :to, 3, type: :string

  field :state_changed_at_ms, 4,
    proto3_optional: true,
    type: :int64,
    json_name: "stateChangedAtMs"
end

defmodule Gamend.Realtime.V1.GroupInviteEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.GroupInviteEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :group_id, 1, type: :string, json_name: "groupId"
  field :group_title, 2, proto3_optional: true, type: :string, json_name: "groupTitle"
  field :user_id, 3, proto3_optional: true, type: :string, json_name: "userId"
  field :reason, 4, proto3_optional: true, type: :string
end

defmodule Gamend.Realtime.V1.PartyInviteEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PartyInviteEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :party_id, 1, type: :string, json_name: "partyId"
  field :user_id, 2, type: :string, json_name: "userId"
end

defmodule Gamend.Realtime.V1.WalletChange do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.WalletChange",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :currency, 1, type: :string
  field :balance, 2, type: :int64
  field :delta, 3, type: :sint64
end

defmodule Gamend.Realtime.V1.InventoryChange do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.InventoryChange",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :item, 1, type: :string
  field :quantity, 2, type: :int64
  field :delta, 3, type: :sint64
end

defmodule Gamend.Realtime.V1.Purchase do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Purchase",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :order_id, 2, type: :string, json_name: "orderId"
  field :provider, 3, type: :string
  field :provider_transaction_id, 4, type: :string, json_name: "providerTransactionId"
  field :status, 5, type: :string
  field :product_id, 6, type: :string, json_name: "productId"
  field :provider_product_id, 7, type: :string, json_name: "providerProductId"
  field :quantity, 8, type: :int64
  field :currency, 9, type: :string
  field :amount, 10, type: :int64
  field :environment, 11, type: :string
  field :purchased_at_ms, 12, type: :int64, json_name: "purchasedAtMs"
  field :expires_at_ms, 13, type: :int64, json_name: "expiresAtMs"
  field :revoked_at_ms, 14, type: :int64, json_name: "revokedAtMs"
end

defmodule Gamend.Realtime.V1.Entitlement do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Entitlement",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :key, 2, type: :string
  field :status, 3, type: :string
  field :product_id, 4, type: :string, json_name: "productId"
  field :source_purchase_id, 5, type: :string, json_name: "sourcePurchaseId"
  field :starts_at_ms, 6, type: :int64, json_name: "startsAtMs"
  field :expires_at_ms, 7, type: :int64, json_name: "expiresAtMs"
  field :revoked_at_ms, 8, type: :int64, json_name: "revokedAtMs"
  field :metadata_json, 9, type: :bytes, json_name: "metadataJson"
end

defmodule Gamend.Realtime.V1.ChatRead do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ChatRead",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :chat_type, 1, type: :string, json_name: "chatType"
  field :chat_ref_id, 2, type: :string, json_name: "chatRefId"
  field :last_read_message_id, 3, type: :string, json_name: "lastReadMessageId"
end

defmodule Gamend.Realtime.V1.ChatMute do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ChatMute",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :scope, 1, type: :string
  field :scope_ref_id, 2, type: :string, json_name: "scopeRefId"
  field :expires_at_seconds, 3, type: :int64, json_name: "expiresAtSeconds"
  field :reason, 4, type: :string
end

defmodule Gamend.Realtime.V1.ChatUnmute do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ChatUnmute",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :scope, 1, type: :string
  field :scope_ref_id, 2, type: :string, json_name: "scopeRefId"
end

defmodule Gamend.Realtime.V1.TournamentEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.TournamentEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :tournament_id, 1, type: :string, json_name: "tournamentId"
  field :slug, 2, type: :string
  field :state, 3, type: :string
  field :entry_count, 4, proto3_optional: true, type: :int32, json_name: "entryCount"
end

defmodule Gamend.Realtime.V1.TournamentMatchEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.TournamentMatchEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :tournament_id, 1, type: :string, json_name: "tournamentId"
  field :slug, 2, type: :string
  field :match_id, 3, type: :string, json_name: "matchId"
  field :round, 4, type: :int32
  field :deadline_at_ms, 5, type: :int64, json_name: "deadlineAtMs"
  field :winner_entry_id, 6, type: :string, json_name: "winnerEntryId"
end

defmodule Gamend.Realtime.V1.LeaderboardEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.LeaderboardEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :leaderboard_id, 1, type: :string, json_name: "leaderboardId"
  field :slug, 2, type: :string
end

defmodule Gamend.Realtime.V1.MatchmakingFound.MatchParamsEntry do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MatchmakingFound.MatchParamsEntry",
    map: true,
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :key, 1, type: :string
  field :value, 2, type: :string
end

defmodule Gamend.Realtime.V1.MatchmakingFound do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MatchmakingFound",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :lobby_id, 1, type: :string, json_name: "lobbyId"

  field :match_params, 2,
    repeated: true,
    type: Gamend.Realtime.V1.MatchmakingFound.MatchParamsEntry,
    json_name: "matchParams",
    map: true
end

defmodule Gamend.Realtime.V1.MatchmakingTicketQueued.MatchParamsEntry do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MatchmakingTicketQueued.MatchParamsEntry",
    map: true,
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :key, 1, type: :string
  field :value, 2, type: :string
end

defmodule Gamend.Realtime.V1.MatchmakingTicketQueued do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MatchmakingTicketQueued",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :ticket_id, 1, type: :string, json_name: "ticketId"

  field :match_params, 2,
    repeated: true,
    type: Gamend.Realtime.V1.MatchmakingTicketQueued.MatchParamsEntry,
    json_name: "matchParams",
    map: true

  field :queued_at_ms, 3, type: :int64, json_name: "queuedAtMs"
  field :requeued, 4, type: :bool
end

defmodule Gamend.Realtime.V1.MatchmakingTicketCancelled do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.MatchmakingTicketCancelled",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :ticket_id, 1, type: :string, json_name: "ticketId"
  field :reason, 2, type: :string
end

defmodule Gamend.Realtime.V1.ReadyCheckParticipant do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ReadyCheckParticipant",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :user_id, 1, type: :string, json_name: "userId"
  field :display_name, 2, type: :string, json_name: "displayName"
  field :state, 3, type: :string
  field :responded_at_ms, 4, type: :int64, json_name: "respondedAtMs"
end

defmodule Gamend.Realtime.V1.ReadyCheckState do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.ReadyCheckState",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :kind, 2, type: :string
  field :status, 3, type: :string
  field :lobby_id, 4, type: :string, json_name: "lobbyId"
  field :deadline_at_ms, 5, type: :int64, json_name: "deadlineAtMs"
  field :total, 6, type: :int32
  field :ready_count, 7, type: :int32, json_name: "readyCount"
  field :your_state, 8, type: :string, json_name: "yourState"
  field :reason, 9, type: :string
  field :participants, 10, repeated: true, type: Gamend.Realtime.V1.ReadyCheckParticipant
  field :party_id, 11, type: :string, json_name: "partyId"
  field :opened_by, 12, type: :string, json_name: "openedBy"
  field :metadata_json, 13, type: :bytes, json_name: "metadataJson"
end

defmodule Gamend.Realtime.V1.KvEntry do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.KvEntry",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :key, 1, type: :string
  field :user_id, 2, proto3_optional: true, type: :string, json_name: "userId"
  field :lobby_id, 3, proto3_optional: true, type: :string, json_name: "lobbyId"
  field :data_json, 4, proto3_optional: true, type: :bytes, json_name: "dataJson"
  field :metadata_json, 5, proto3_optional: true, type: :bytes, json_name: "metadataJson"
  field :data_pb, 6, proto3_optional: true, type: :bytes, json_name: "dataPb"
end

defmodule Gamend.Realtime.V1.PlayResult do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PlayResult",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :user_id, 2, type: :string, json_name: "userId"
  field :lobby_id, 3, type: :string, json_name: "lobbyId"
  field :kind, 4, type: :string
  field :visibility, 5, type: :string
  field :status, 6, type: :string
  field :metadata_json, 7, type: :bytes, json_name: "metadataJson"
  field :started_at_ms, 8, proto3_optional: true, type: :int64, json_name: "startedAtMs"
  field :ended_at_ms, 9, proto3_optional: true, type: :int64, json_name: "endedAtMs"
end

defmodule Gamend.Realtime.V1.PlayResultEvent do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PlayResultEvent",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :result_id, 2, type: :string, json_name: "resultId"
  field :elapsed_ms, 3, type: :int64, json_name: "elapsedMs"
  field :key, 4, type: :string
  field :value_json, 5, type: :bytes, json_name: "valueJson"
  field :metadata_json, 6, type: :bytes, json_name: "metadataJson"
end

defmodule Gamend.Realtime.V1.PlayResultEventPushed do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.PlayResultEventPushed",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :result_id, 1, type: :string, json_name: "resultId"
  field :event, 2, type: Gamend.Realtime.V1.PlayResultEvent
end

defmodule Gamend.Realtime.V1.AccountBan do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.AccountBan",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :expires_at_ms, 1, proto3_optional: true, type: :int64, json_name: "expiresAtMs"
  field :reason, 2, type: :string
end

defmodule Gamend.Realtime.V1.Empty do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Empty",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3
end

defmodule Gamend.Realtime.V1.Friendship do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.Friendship",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :string
  field :requester_id, 2, type: :string, json_name: "requesterId"
  field :target_id, 3, type: :string, json_name: "targetId"
  field :status, 4, type: :string
end

defmodule Gamend.Realtime.V1.WebrtcAnswer do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.WebrtcAnswer",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :sdp, 1, type: :string
  field :type, 2, type: :string
end

defmodule Gamend.Realtime.V1.WebrtcIce do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.WebrtcIce",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :candidate, 1, type: :string
  field :sdpMid, 2, proto3_optional: true, type: :string
  field :sdpMLineIndex, 3, proto3_optional: true, type: :int32
  field :usernameFragment, 4, proto3_optional: true, type: :string
end

defmodule Gamend.Realtime.V1.WebrtcChannelOpen do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.WebrtcChannelOpen",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :channel, 1, type: :string
end

defmodule Gamend.Realtime.V1.WebrtcState do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.WebrtcState",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :state, 1, type: :string
end

defmodule Gamend.Realtime.V1.SignalingPeer do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.SignalingPeer",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :user_id, 1, type: :string, json_name: "userId"
  field :role, 2, type: :string
end

defmodule Gamend.Realtime.V1.SignalingPeerLeft do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.SignalingPeerLeft",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :user_id, 1, type: :string, json_name: "userId"
end

defmodule Gamend.Realtime.V1.SignalingSdp do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.SignalingSdp",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :sdp, 1, type: :string
  field :from_user_id, 2, type: :string, json_name: "fromUserId"
end

defmodule Gamend.Realtime.V1.SignalingIce do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.SignalingIce",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :candidate, 1, type: :string
  field :from_user_id, 2, type: :string, json_name: "fromUserId"
end

defmodule Gamend.Realtime.V1.SignalingRoomClosed do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.SignalingRoomClosed",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :room_id, 1, type: :string, json_name: "roomId"
end

defmodule Gamend.Realtime.V1.RpcCall do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.RpcCall",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  oneof(:args, 0)

  field :id, 1, type: :uint32
  field :plugin, 2, type: :string
  field :fn, 3, type: :string
  field :args_json, 4, type: :bytes, json_name: "argsJson", oneof: 0
  field :args_raw, 5, type: :bytes, json_name: "argsRaw", oneof: 0
  field :idempotency_key, 6, type: :string, json_name: "idempotencyKey"
end

defmodule Gamend.Realtime.V1.RpcReply do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.RpcReply",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  oneof(:data, 0)

  field :id, 1, type: :uint32
  field :data_json, 2, type: :bytes, json_name: "dataJson", oneof: 0
  field :data_raw, 3, type: :bytes, json_name: "dataRaw", oneof: 0
end

defmodule Gamend.Realtime.V1.RpcError do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.RpcError",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  field :id, 1, type: :uint32
  field :error, 2, type: :string
end

defmodule Gamend.Realtime.V1.RtcEnvelope do
  @moduledoc false

  use Protobuf,
    full_name: "gamend.realtime.v1.RtcEnvelope",
    protoc_gen_elixir_version: "0.17.0",
    syntax: :proto3

  oneof(:msg, 0)

  field :call_hook, 1, type: Gamend.Realtime.V1.RpcCall, json_name: "callHook", oneof: 0
  field :hook_reply, 2, type: Gamend.Realtime.V1.RpcReply, json_name: "hookReply", oneof: 0
  field :hook_error, 3, type: Gamend.Realtime.V1.RpcError, json_name: "hookError", oneof: 0
end
