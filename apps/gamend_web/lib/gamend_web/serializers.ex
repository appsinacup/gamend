defmodule GamendWeb.Serializers do
  @moduledoc """
  Shared JSON payload serializers used by API controllers and channels.

  ## Null policy

  String-typed fields are never `null` — an unset value serializes as `""`.
  Game clients (Godot in particular) choke on `null` where they expect a
  string. Datetimes, numbers and objects keep `null` where absence is
  semantic (e.g. `ends_at: null` = permanent).
  """

  alias Gamend.Accounts
  alias Gamend.Accounts.Preferences, as: AccountPreferences
  alias Gamend.Accounts.User
  alias Gamend.Bans
  alias Gamend.Groups
  alias Gamend.Groups.Roles
  alias Gamend.Leaderboards
  alias Gamend.Leaderboards.Leaderboard
  alias Gamend.Lobbies
  alias Gamend.Lobbies.SpectatorTracker
  alias Gamend.Mail.Message, as: MailMessage
  alias Gamend.Notifications
  alias Gamend.Parties
  alias Gamend.Sent
  alias GamendWeb.CoreComponents
  alias GamendWeb.Features
  alias GamendWeb.NotificationEmail

  require Gamend.ReadyChecks.ParticipantState, as: ParticipantState

  @doc """
  What the site's `player_card/1` draws about `user` beside their name and
  avatar, from the host's hooks, for a client to draw the same card: `title`
  (`user_title_text/1`), `title_class` (`user_title_class/2`), `badge`
  (`user_badge_text/1`) and `mark` (`user_mark_text/1`), each `""` for none.
  In the current locale.
  """
  @spec player_card(User.t()) :: map()
  def player_card(%User{} = user) do
    title = CoreComponents.user_title_text(user)

    %{
      title: title || "",
      title_class: CoreComponents.user_title_class(user, title) || "",
      badge: CoreComponents.user_badge_text(user) || "",
      mark: CoreComponents.user_mark_text(user) || ""
    }
  end

  @doc "`fun` run in `reader`'s language (the one they last read the site in), for `player_card/1`."
  @spec in_reader_locale(User.t() | nil, (-> result)) :: result when result: var
  def in_reader_locale(reader, fun),
    do: NotificationEmail.in_locale(AccountPreferences.locale(reader), fun)

  @doc """
  A user as someone watching their lobby from outside it sees them:
  `User.serialize_brief/1` with the metadata cut to the keys the host made
  public (`:public_user_metadata_keys`, none by default). A game keeps position,
  destination or study state in there, which is for the people in the room.
  """
  @spec public_brief(User.t()) :: map()
  def public_brief(%User{} = user) do
    metadata =
      case Features.public_user_metadata_keys() do
        [] -> %{}
        keys -> user |> User.shared_metadata() |> Map.take(keys)
      end

    user |> User.serialize_brief() |> Map.put(:metadata, metadata)
  end

  @doc """
  A user as someone with no tie to them sees them: `public_brief/1` with the
  presence blank (`no_presence/0`). Whether a player is online, and when they
  last were, is for their friends and for whoever is in a lobby, party or group
  with them, or watching their lobby. A pending request and a block are no tie:
  anyone can make either.
  """
  @spec stranger_brief(User.t()) :: map()
  def stranger_brief(%User{} = user), do: user |> public_brief() |> Map.merge(no_presence())

  @doc "The presence fields for a reader who may not have them: offline, last seen at the epoch."
  @spec no_presence() :: %{is_online: false, last_seen_at: DateTime.t()}
  def no_presence,
    do: %{is_online: false, last_seen_at: User.last_seen_at_or_fallback(%User{last_seen_at: nil})}

  @doc """
  The raw `display_name` column for a user id, `""` when unset or unknown.

  For a wire field literally named `display_name`, which the API conventions
  define as the person's *chosen* name, shipped alongside `username`. A client
  wanting a label reads both. Not a label: for one, `Gamend.Accounts.display_name/1`
  falls back to the username.
  """
  @spec display_name(Ecto.UUID.t() | nil) :: String.t()
  def display_name(nil), do: ""

  def display_name(user_id) do
    case Accounts.get_user(user_id) do
      %{display_name: name} when is_binary(name) -> name
      _ -> ""
    end
  end

  @doc """
  Serializes a ready check for its participants.

  A `"ready"` check lists every participant and their state — lobby members
  already see each other. An `"accept"` check returns counts and the viewer's
  own state only: a match that may still dissolve should not reveal who the
  player was paired with.
  """
  @spec serialize_ready_check(term(), keyword()) :: map() | nil
  def serialize_ready_check(check, opts \\ [])

  def serialize_ready_check(nil, _opts), do: nil

  def serialize_ready_check(check, opts) do
    participants = ready_check_participants(check)
    viewer_id = Keyword.get(opts, :viewer_id)

    base = %{
      id: check.id,
      kind: check.kind,
      status: check.status,
      lobby_id: check.lobby_id || "",
      party_id: check.party_id || "",
      deadline_at: check.deadline_at,
      opened_by: check.opened_by || "",
      reason: check.reason || "",
      metadata: check.metadata || %{},
      total: length(participants),
      ready_count: Enum.count(participants, &(&1.state == ParticipantState.ready())),
      your_state: viewer_state(participants, viewer_id)
    }

    if check.kind == ParticipantState.ready() do
      Map.put(base, :participants, Enum.map(participants, &serialize_ready_participant/1))
    else
      base
    end
  end

  defp serialize_ready_participant(participant) do
    %{
      user_id: participant.user_id,
      display_name: display_name(participant.user_id),
      state: participant.state,
      responded_at: participant.responded_at
    }
  end

  defp ready_check_participants(check) do
    case loaded_assoc(check, :participants) do
      nil -> []
      participants -> participants
    end
  end

  defp viewer_state(_participants, nil), do: ""

  defp viewer_state(participants, viewer_id) do
    case Enum.find(participants, &(&1.user_id == viewer_id)) do
      nil -> ""
      participant -> participant.state
    end
  end

  @spec serialize_notification(term()) :: map()
  def serialize_notification(notification) do
    sender = loaded_assoc(notification, :sender)
    # Read before `group_of/1`, whose spec tells dialyzer the struct's
    # metadata is a map, so a fallback after it reads as dead code.
    metadata = notification.metadata || %{}

    %{
      id: notification.id,
      sender_id: notification.sender_id || "",
      sender_name: assoc_display_name(sender),
      recipient_id: notification.recipient_id,
      title: notification.title,
      content: notification.content || "",
      icon_url: notification.icon_url || "",
      group: Notifications.group_of(notification) || "",
      metadata: metadata,
      read: notification.read == true,
      inserted_at: notification.inserted_at
    }
  end

  @doc "An email or push that went out (`GamendWeb.Schemas.SentMessage`)."
  @spec serialize_sent_message(Gamend.Sent.SentMessage.t()) :: map()
  def serialize_sent_message(sent) do
    %{
      id: sent.id,
      channel: sent.channel,
      kind: sent.kind,
      group: sent.group_key || "",
      batch_id: sent.batch_id || "",
      user_id: sent.user_id || "",
      user_name: assoc_display_name(loaded_assoc(sent, :user)),
      address: sent.address || "",
      subject: sent.subject || "",
      body: sent.body || %{},
      status: sent.status,
      reason: sent.reason || "",
      inserted_at: sent.inserted_at
    }
  end

  @doc """
  A sent message with its text and HTML copies
  (`GamendWeb.Schemas.SentMessagePreview`): an email as its reader saw it,
  drawn in today's layout.
  """
  @spec serialize_sent_preview(Gamend.Sent.SentMessage.t()) :: map()
  def serialize_sent_preview(sent) do
    message = Sent.message(sent)

    Map.merge(serialize_sent_message(sent), %{
      text: if(message, do: MailMessage.to_text(message), else: ""),
      html: (message && MailMessage.to_html(message)) || ""
    })
  end

  @doc """
  The signed-in user as `GET /me` sends it (`GamendWeb.Schemas.CurrentUser`),
  with their player card (`player_card/1`).
  Every change to the caller's own account answers the same, so a client
  never merges a partial echo into its copy.
  """
  @spec serialize_current_user(User.t()) :: map()
  def serialize_current_user(%User{} = user) do
    %{
      id: user.id,
      email: user.email || "",
      profile_url: User.public_avatar_url(user) || "",
      metadata: user.metadata || %{},
      username: user.username || "",
      display_name: user.display_name || "",
      lobby_id: user.lobby_id || "",
      party_id: user.party_id || "",
      is_online: user.is_online || false,
      last_seen_at: User.last_seen_at_or_fallback(user),
      linked_providers: Accounts.get_linked_providers(user),
      has_password: Accounts.has_password?(user),
      ban: user.id |> Bans.account_ban() |> serialize_account_ban(),
      # What the site's player card draws beside the name (`player_card/1`):
      # a client's own bar draws the reader as the site's does.
      card: player_card(user)
    }
  end

  @doc """
  An account's ban as the API sends it (`GamendWeb.Schemas.AccountBan`): when
  it ends (nil for permanent) and why. nil when the account is not banned.
  """
  @spec serialize_account_ban(Bans.Ban.t() | nil) :: map() | nil
  def serialize_account_ban(nil), do: nil

  def serialize_account_ban(%Bans.Ban{} = ban),
    do: %{expires_at: ban.expires_at, reason: ban.reason || ""}

  @spec serialize_chat_message(term(), keyword()) :: map()
  def serialize_chat_message(message, opts \\ []) do
    sender = loaded_assoc(message, :sender)

    %{
      id: message.id,
      content: message.content,
      metadata: message.metadata || %{},
      sender_id: message.sender_id,
      sender_name: assoc_display_name(sender),
      chat_type: message.chat_type,
      chat_ref_id: message.chat_ref_id,
      inserted_at: message.inserted_at
    }
    |> maybe_put(:updated_at, message.updated_at, Keyword.get(opts, :include_updated_at, false))
    |> maybe_put(
      :sender_email,
      if(sender, do: sender.email, else: ""),
      Keyword.get(opts, :include_sender_email, false)
    )
  end

  @doc """
  A purchase as the payment API answers it, and the user channel's
  `purchase_updated` carries it.
  """
  @spec serialize_purchase(Gamend.Payments.Purchase.t()) :: map()
  def serialize_purchase(purchase) do
    %{
      id: purchase.id,
      order_id: purchase.order_id || "",
      provider: purchase.provider || "",
      provider_transaction_id: purchase.provider_transaction_id || "",
      status: purchase.status || "",
      product_id: purchase.product_id,
      provider_product_id: purchase.provider_product_id || "",
      quantity: purchase.quantity,
      currency: purchase.currency || "",
      amount: purchase.amount,
      environment: purchase.environment || "",
      purchased_at: purchase.purchased_at,
      expires_at: purchase.expires_at,
      revoked_at: purchase.revoked_at
    }
  end

  @doc """
  An entitlement as `GET /api/v1/payments/entitlements` lists it, and the
  user channel's `entitlement_changed` carries it.
  """
  @spec serialize_entitlement(Gamend.Payments.Entitlement.t()) :: map()
  def serialize_entitlement(entitlement) do
    %{
      id: entitlement.id,
      key: entitlement.key || "",
      status: entitlement.status || "",
      product_id: entitlement.product_id || "",
      source_purchase_id: entitlement.source_purchase_id || "",
      starts_at: entitlement.starts_at,
      expires_at: entitlement.expires_at,
      revoked_at: entitlement.revoked_at,
      metadata: entitlement.metadata || %{}
    }
  end

  @doc """
  A leaderboard as the player and admin APIs send it
  (`GamendWeb.Schemas.Leaderboard`), for `reader` (nil for no one): whether
  it has an all-time ranking (`Leaderboards.all_time?/1`) and where it is
  climbed, the host's button beside its title (`Leaderboards.host_action/2`),
  as the leaderboards page draws them.
  """
  @spec serialize_leaderboard(Leaderboard.t(), String.t() | nil) :: map()
  def serialize_leaderboard(%Leaderboard{} = lb, reader \\ nil) do
    %{
      id: lb.id,
      slug: lb.slug,
      title: lb.title,
      description: lb.description || "",
      icon_url: lb.icon_url || "",
      sort_order: to_string(lb.sort_order),
      operator: to_string(lb.operator),
      starts_at: lb.starts_at,
      ends_at: lb.ends_at,
      is_active: Leaderboard.active?(lb),
      all_time: Leaderboards.all_time?(lb),
      action: leaderboard_action(Leaderboards.host_action(lb.slug, reader)),
      metadata: lb.metadata || %{},
      user_metadata_keys: lb.user_metadata_keys || [],
      inserted_at: lb.inserted_at,
      updated_at: lb.updated_at
    }
  end

  defp leaderboard_action({label, path}), do: %{label: label, path: path}
  defp leaderboard_action(_action), do: nil

  @doc """
  A tournament match as the player and admin APIs send it
  (`GamendWeb.Schemas.TournamentMatch`); `leaders` maps each entry id to its
  leader's user id.
  """
  @spec serialize_tournament_match(term(), %{optional(term()) => term()}) :: map()
  def serialize_tournament_match(match, leaders) do
    %{
      id: match.id,
      bracket_index: match.bracket_index,
      round: match.round,
      slot: match.slot,
      a_entry_id: match.a_entry_id || "",
      b_entry_id: match.b_entry_id || "",
      a_leader_id: leaders[match.a_entry_id] || "",
      b_leader_id: leaders[match.b_entry_id] || "",
      winner_entry_id: match.winner_entry_id || "",
      deadline_at: match.deadline_at,
      resolved_at: match.resolved_at,
      metadata: match.metadata || %{}
    }
  end

  @spec serialize_quest_progress(term()) :: map()
  def serialize_quest_progress(progress) do
    %{
      id: progress.id,
      user_id: progress.user_id,
      quest_key: progress.quest_key,
      period_key: progress.period_key,
      objective_progress: progress.objective_progress,
      status: progress.status,
      completed_at: progress.completed_at,
      claimed_at: progress.claimed_at,
      metadata: progress.metadata || %{},
      inserted_at: progress.inserted_at,
      updated_at: progress.updated_at
    }
  end

  @spec serialize_lobby(term(), keyword()) :: map()
  def serialize_lobby(lobby, opts \\ []) do
    host = loaded_assoc(lobby, :host)

    %{
      id: lobby.id,
      title: lobby.title,
      host_id: lobby.host_id || "",
      host_name: assoc_or_lookup_display_name(host, lobby.host_id),
      hostless: lobby.hostless,
      max_users: lobby.max_users,
      is_hidden: lobby.is_hidden,
      is_locked: lobby.is_locked,
      state: lobby.state,
      state_changed_at: lobby.state_changed_at,
      metadata: lobby.metadata || %{}
    }
    |> maybe_put(
      :is_passworded,
      lobby.password_hash != nil,
      Keyword.get(opts, :include_passworded, false)
    )
    |> maybe_put(:slowdown, lobby.slowdown, Keyword.get(opts, :include_slowdown, false))
    |> maybe_put(
      :spectator_count,
      SpectatorTracker.count(lobby.id),
      Keyword.get(opts, :include_spectator_count, false)
    )
    |> maybe_put(
      :members,
      serialize_lobby_members(lobby, Keyword.get(opts, :outsider, false)),
      Keyword.get(opts, :include_members, false)
    )
  end

  # Uses members already loaded onto the struct (e.g. by the broadcast source)
  # so the per-socket channel fan-out never re-queries; falls back to a single
  # query for callers that pass a bare lobby (HTTP controllers). `outsider?` is
  # a reader who is not in the lobby: a spectator, or anyone reading it by id.
  defp serialize_lobby_members(lobby, outsider?) do
    serialize = if outsider?, do: &public_brief/1, else: &User.serialize_brief/1

    case loaded_assoc(lobby, :memberships) do
      nil -> Lobbies.get_lobby_members(lobby)
      members -> members
    end
    |> Enum.map(serialize)
  end

  @spec serialize_group(term(), keyword()) :: map()
  def serialize_group(group, opts \\ []) do
    creator = loaded_assoc(group, :creator)

    %{
      id: group.id,
      title: group.title,
      slug: group.slug || "",
      description: group.description || "",
      icon_url: group.icon_url || "",
      type: group.type,
      max_members: group.max_members,
      creator_id: response_id(group.creator_id),
      creator_name: assoc_or_lookup_display_name(creator, group.creator_id),
      metadata: group.metadata || %{}
    }
    |> maybe_put(:member_count, member_count(group, opts), include_member_count?(opts))
    |> Map.merge(group_role(opts))
    |> maybe_put(:slowdown, group.slowdown, Keyword.get(opts, :include_slowdown, false))
    |> maybe_put(:inserted_at, group.inserted_at, Keyword.get(opts, :include_timestamps, false))
    |> maybe_put(:updated_at, group.updated_at, Keyword.get(opts, :include_timestamps, false))
  end

  # `role:`, the reader's role in it, or nil for one who is not a member.
  defp group_role(opts) do
    case Keyword.fetch(opts, :role) do
      {:ok, nil} ->
        %{my_role: "", my_permissions: []}

      {:ok, role} ->
        %{name: name, permissions: permissions} = Roles.get(role)
        %{my_role: name, my_permissions: permissions}

      :error ->
        %{}
    end
  end

  @doc "A role a group's members can have."
  @spec serialize_group_role(Roles.role()) :: map()
  def serialize_group_role(role),
    do: %{role: role.name, title: role.label, rank: role.rank, permissions: role.permissions}

  @doc """
  A group's member. `reader` is who it is for: a `:member` of the group sees
  presence, a `:stranger` does not, and `:anonymous` no avatar either.
  """
  @spec serialize_group_member(term(), :member | :stranger | :anonymous) :: map()
  def serialize_group_member(member, reader \\ :member) do
    user = loaded_assoc(member, :user)
    role = Roles.get(member.role)

    presence =
      if user != nil and reader == :member,
        do: %{
          is_online: user.is_online || false,
          last_seen_at: User.last_seen_at_or_fallback(user)
        },
        else: no_presence()

    profile_url = if user != nil and reader != :anonymous, do: User.public_avatar_url(user)

    Map.merge(presence, %{
      id: member.id,
      user_id: member.user_id,
      group_id: member.group_id,
      role: role.name,
      permissions: role.permissions,
      username: (user && user.username) || "",
      display_name: (user && user.display_name) || "",
      profile_url: profile_url || "",
      inserted_at: member.inserted_at
    })
  end

  @spec serialize_party(term(), keyword()) :: map()
  def serialize_party(party, opts \\ []) do
    leader = loaded_assoc(party, :leader)

    %{
      id: party.id,
      leader_id: party.leader_id,
      leader_name: assoc_or_lookup_display_name(leader, party.leader_id),
      max_size: party.max_size,
      metadata: party.metadata || %{},
      members: serialize_party_members(party)
    }
    |> maybe_put(:inserted_at, party.inserted_at, Keyword.get(opts, :include_timestamps, false))
    |> maybe_put(:updated_at, party.updated_at, Keyword.get(opts, :include_timestamps, false))
  end

  # Uses members already loaded onto the struct (e.g. by the broadcast source)
  # so the per-socket channel fan-out never re-queries.
  defp serialize_party_members(party) do
    case loaded_assoc(party, :members) do
      nil -> Parties.get_party_members(party.id)
      members -> members
    end
    |> Enum.map(&User.serialize_brief/1)
  end

  @doc """
  A KV entry for the admin API. `data` is the stored value; an entry is scoped
  to a user or a lobby (or neither), and the unused scope is `""` per the null
  policy above. The two admin KV controllers each carried a private copy.
  """
  @spec serialize_kv_entry(Gamend.KV.Entry.t()) :: map()
  def serialize_kv_entry(entry) do
    %{
      id: entry.id,
      key: entry.key,
      user_id: entry.user_id || "",
      lobby_id: entry.lobby_id || "",
      data: entry.value || %{},
      metadata: entry.metadata || %{},
      inserted_at: entry.inserted_at,
      updated_at: entry.updated_at
    }
  end

  defp loaded_assoc(struct, field) do
    value = Map.get(struct, field)

    if Ecto.assoc_loaded?(value), do: value, else: nil
  end

  # `sender_name`, `host_name`, `creator_name` and `leader_name` are labels for a
  # person, so they follow `Gamend.Accounts.display_name/1`: the display name,
  # else the username, as a party or group invite's `sender_name` (built in
  # core) does, so the same field never names the same player two ways. A
  # deleted user is `""`.
  #
  # Not `display_name:` fields — those carry the raw column (see `display_name/1`).
  defp assoc_display_name(%User{} = user), do: Accounts.display_name(user)
  defp assoc_display_name(_assoc), do: ""

  defp assoc_or_lookup_display_name(_assoc, nil), do: ""
  defp assoc_or_lookup_display_name(%User{} = user, _id), do: Accounts.display_name(user)
  defp assoc_or_lookup_display_name(_assoc, id), do: Accounts.display_name(id)

  # A group with no creator (a system group) has no creator id — emit the empty
  # string, not a -1 sentinel. The REST contract types creator_id as a string,
  # so -1 arrived at typed clients as a NUMBER and failed to assign; the proto
  # path already had to translate it back (see EventCodec.creator_id/1).
  defp response_id(nil), do: ""
  defp response_id(id), do: id

  defp maybe_put(map, _key, _value, false), do: map
  defp maybe_put(map, key, value, true), do: Map.put(map, key, value)

  defp include_member_count?(opts) do
    Keyword.has_key?(opts, :member_counts) || Keyword.get(opts, :include_member_count, false)
  end

  defp member_count(group, opts) do
    member_counts = Keyword.get(opts, :member_counts)

    if is_map(member_counts) do
      Map.get(member_counts, group.id) || Groups.count_group_members(group.id)
    else
      Groups.count_group_members(group.id)
    end
  end
end
