defmodule Gamend.Groups.Invites do
  @moduledoc """
  Group invitations: creating, accepting, declining, cancelling, and
  listing/counting pending invites.

  Public API is re-exported by `Gamend.Groups`.
  """

  import Ecto.Query, warn: false
  use Nebulex.Caching, cache: Gamend.Cache

  alias Gamend.Accounts.User
  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Groups.GroupInvite
  alias Gamend.Groups.GroupJoinRequest
  alias Gamend.Groups.GroupMember
  alias Gamend.Groups.JoinRequests
  alias Gamend.Groups.Shared
  alias Gamend.Lock
  alias Gamend.Repo

  require Gamend.Groups.GroupInviteStatus, as: GroupInviteStatus
  require Gamend.Groups.GroupPermission, as: GroupPermission
  require Gamend.Notifications.NotificationType, as: NotificationType

  @full "full"

  @doc "Count pending invitations for a user."
  @spec count_invitations(Ecto.UUID.t()) :: non_neg_integer()
  @decorate cacheable(
              key: {:group_invites, :count, Shared.invite_cache_version(user_id), user_id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def count_invitations(user_id) when is_binary(user_id) do
    import Ecto.Query

    from(i in GroupInvite,
      where: i.recipient_id == ^user_id and i.status == ^GroupInviteStatus.pending(),
      select: count(i.id)
    )
    |> Repo.one()
    |> Kernel.||(0)
  end

  @doc "Count group invitations sent by a user."
  @spec count_sent_invitations(Ecto.UUID.t()) :: non_neg_integer()
  @decorate cacheable(
              key: {:group_invites, :count_sent, Shared.invite_cache_version(user_id), user_id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def count_sent_invitations(user_id) when is_binary(user_id) do
    import Ecto.Query

    from(i in GroupInvite,
      where: i.sender_id == ^user_id and i.status == ^GroupInviteStatus.pending(),
      select: count(i.id)
    )
    |> Repo.one()
    |> Kernel.||(0)
  end

  # Deliberately stricter than the party rule, which also accepts
  # `Groups.shared_group_member?/2`. Accepting a shared group here would be
  # circular on the surface it is meant to protect: anyone can join a public
  # group, so "we are in a group together" is a connection a stranger can grant
  # themselves. A friendship cannot be — it needs the other person to accept.
  #
  # Classes do not lose anything to this: a student joins a class by entering
  # the code their teacher gives out, which is a pull, not an invite.
  #
  # A host whose groups are teams of colleagues (`invites: :anyone`) drops it:
  # a colleague is not a friend there, and the invite is still theirs to accept.
  defp connected?(admin_id, target_user_id) do
    Groups.invite_anyone?() or Friends.friends?(admin_id, target_user_id)
  end

  @doc """
  Invite a user to a group. Creates a `GroupInvite` record and sends
  an informational notification. The invite record is independent of the
  notification — deleting notifications does not affect pending invites.

  If the target user already has a pending join request for this group,
  the request is automatically approved instead of creating an invite.
  In that case, returns `{:ok, :request_approved}`.

  The admin must already be connected to the target — a friendship, or a group
  they are both already in. Without that an admin could put any user id at all
  into a group with them, which made a group invite a weaker control than a
  party invite, where `Parties.check_leader_connected_to_target/2` has always
  required a connection. On a service children can reach, being addable to a
  stranger's group is the contact path that matters, so the two now agree.
  Returns `{:error, :not_connected}`. A host that sets `Gamend.Groups`'
  `invites` to `anyone` (teams of colleagues) lets an admin invite any account.
  """
  @spec invite_to_group(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupInvite.t()}
          | {:ok, :request_approved}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def invite_to_group(admin_id, group_id, target_user_id)
      when is_binary(admin_id) and is_binary(group_id) and is_binary(target_user_id) do
    group = Groups.get_group(group_id)

    cond do
      is_nil(group) ->
        {:error, :not_found}

      not may_invite?(admin_id, group_id) ->
        {:error, :not_admin}

      Groups.member?(group_id, target_user_id) ->
        {:error, :already_member}

      Friends.blocked?(admin_id, target_user_id) ->
        {:error, :blocked}

      not connected?(admin_id, target_user_id) ->
        {:error, :not_connected}

      true ->
        import Ecto.Query

        # If the target user has a pending join request for this group,
        # auto-approve it instead of creating a separate invite. An inviter
        # who may not approve requests sends an ordinary invite.
        pending_request =
          Repo.get_by(GroupJoinRequest,
            group_id: group_id,
            user_id: target_user_id,
            status: GroupInviteStatus.pending()
          )

        if pending_request && may_approve?(admin_id, group_id) do
          case JoinRequests.approve_join_request(admin_id, pending_request.id) do
            {:ok, _member} -> {:ok, :request_approved}
            error -> error
          end
        else
          do_create_invite(admin_id, group_id, target_user_id, group)
        end
    end
  end

  defp may_invite?(user_id, group_id),
    do: Groups.can?(user_id, group_id, GroupPermission.invite())

  defp may_approve?(user_id, group_id),
    do: Groups.can?(user_id, group_id, GroupPermission.approve_requests())

  defp do_create_invite(admin_id, group_id, target_user_id, group) do
    case insert_invite(admin_id, group_id, target_user_id) do
      {:ok, invite} ->
        sender = Gamend.Accounts.get_user(admin_id)
        target = Gamend.Accounts.get_user(target_user_id)

        # Send an informational notification (independent of the invite record)
        Gamend.Notifications.admin_create_notification(admin_id, target_user_id, %{
          "title" => "Invited to #{group.title}",
          "content" => "",
          "metadata" => %{
            "type" => NotificationType.group_invite(),
            "group_id" => group_id,
            "group_title" => group.title,
            "sender_name" => Gamend.Accounts.display_name(sender),
            "recipient_name" => Gamend.Accounts.display_name(target)
          }
        })

        Shared.invalidate_invite_cache(admin_id)
        Shared.invalidate_invite_cache(target_user_id)

        {:ok, invite}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The pending-invite cap is the recipient's, so the count and the insert
  # run under the recipient's lock: admins of two groups inviting one player
  # at once each counted the other's invite as not there yet.
  defp insert_invite(admin_id, group_id, target_user_id) do
    Lock.serialize("group_invites_recipient", target_user_id, fn ->
      pending_count =
        Repo.one(
          from(i in GroupInvite,
            where: i.recipient_id == ^target_user_id and i.status == ^GroupInviteStatus.pending(),
            select: count(i.id)
          )
        ) || 0

      if pending_count >= Gamend.Limits.get(:max_group_pending_invites) do
        Repo.rollback(:too_many_pending_invites)
      end

      # Delete any existing invite for this recipient + group (regardless of status)
      # to avoid unique constraint violations on re-invites after accept/decline
      from(i in GroupInvite,
        where: i.recipient_id == ^target_user_id and i.group_id == ^group_id
      )
      |> Repo.in_lock_order(:update)
      |> Repo.delete_all()

      # The group or the recipient may have been deleted since they were read.
      case Repo.rescue_foreign_key(:not_found, fn ->
             %GroupInvite{}
             |> GroupInvite.changeset(%{
               group_id: group_id,
               sender_id: admin_id,
               recipient_id: target_user_id
             })
             |> Repo.insert()
           end) do
        {:ok, invite} -> invite
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Accept a pending group invite by **invite_id**.
  The user must be the recipient of the invite.
  Works for all group types (public, private, hidden).
  """
  @spec accept_invite(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def accept_invite(user_id, invite_id)
      when is_binary(user_id) and is_binary(invite_id) do
    case Repo.get(GroupInvite, invite_id) do
      %GroupInvite{recipient_id: ^user_id, status: GroupInviteStatus.pending()} = invite ->
        do_accept_invite(user_id, invite)

      %GroupInvite{recipient_id: ^user_id} ->
        {:error, :no_invite}

      _other ->
        {:error, :not_found}
    end
  end

  defp do_accept_invite(user_id, invite) do
    group = Groups.get_group(invite.group_id)

    cond do
      is_nil(group) ->
        {:error, :not_found}

      Groups.member?(group.id, user_id) ->
        Shared.invalidate_invite_cache_sync(user_id)
        {:error, :already_member}

      true ->
        group_id = group.id

        # The invite is claimed inside the join, not read once at the top: a
        # cancel or a decline during the `before_group_join` hook still let the
        # player into a private or hidden group, and told the sender they had
        # joined.
        case Shared.do_add_group_member(
               user_id,
               group_id,
               group,
               %{"source" => "invite_accept"},
               fn -> claim_invite(invite) end
             ) do
          {:ok, member} ->
            finalize_invite_accept(user_id, group_id, group, invite)
            {:ok, member}

          {:error, :full} = error ->
            # The group filled up between the invite and acceptance.
            # Mark the invite as declined, notify the sender, and return the error.
            handle_invite_capacity_failure(user_id, invite, group)
            error

          error ->
            error
        end
    end
  end

  # Pending → accepted, or nothing, inside the join's transaction: the
  # transition is what authorises the seat. `:no_invite` when a cancel, a
  # decline or another accept moved it first. A join request the player had
  # waiting is answered by it too: one who may invite but not approve leaves it
  # pending (`invite_to_group/3`).
  defp claim_invite(%GroupInvite{id: id} = invite) do
    from(i in GroupInvite, where: i.id == ^id and i.status == ^GroupInviteStatus.pending())
    |> Repo.compare_and_set(
      set: [status: GroupInviteStatus.accepted(), updated_at: DateTime.utc_now(:second)]
    )
    |> case do
      {:ok, _claimed} -> JoinRequests.settle(invite.recipient_id, invite.group_id)
      {:error, :precondition_failed} -> {:error, :no_invite}
    end
  end

  defp handle_invite_capacity_failure(user_id, invite, group) do
    # Mark the invite as declined so the sender sees it didn't go through,
    # unless it was cancelled or declined meanwhile: then that told them.
    case decline_pending(invite) do
      :ok -> tell_sender_group_full(user_id, invite, group)
      {:error, :not_found} -> :ok
    end
  end

  # Pending → declined, or nothing: a decline, a full group and a cancel
  # landing together answer the sender once.
  defp decline_pending(%GroupInvite{id: id}) do
    from(i in GroupInvite, where: i.id == ^id and i.status == ^GroupInviteStatus.pending())
    |> Repo.update_all(
      set: [status: GroupInviteStatus.declined(), updated_at: DateTime.utc_now(:second)]
    )
    |> case do
      {1, _} -> :ok
      {0, _} -> {:error, :not_found}
    end
  end

  defp tell_sender_group_full(user_id, invite, group) do
    user = Gamend.Accounts.get_user(user_id)
    user_name = Gamend.Accounts.display_name(user)
    group_id = group.id

    Shared.invalidate_invite_cache_sync(user_id)
    Shared.invalidate_invite_cache_sync(invite.sender_id)

    # Retract the original invite notification
    Gamend.Notifications.delete_notification_by(
      invite.sender_id,
      user_id,
      "Invited to #{group.title}"
    )

    # Notify the sender that the invite was declined because the group is full
    Gamend.Notifications.admin_create_notification(
      user_id,
      invite.sender_id,
      %{
        "title" => "#{user_name} couldn't join #{group.title} — full",
        "content" => "",
        "metadata" => %{
          "type" => "group_invite_declined",
          "group_id" => group_id,
          "group_title" => group.title,
          "user_id" => user_id,
          "user_name" => user_name,
          "reason" => @full
        }
      }
    )

    # Real-time PubSub so the sender's UI updates immediately
    Gamend.Broadcast.publish(
      "user:#{invite.sender_id}",
      {:group_invite_declined, %{group_id: group_id, user_id: user_id, reason: @full}}
    )
  end

  # The invite was claimed by the join's transaction (`claim_invite/1`); a
  # recipient has one invite per group.
  defp finalize_invite_accept(user_id, group_id, group, invite) do
    Shared.invalidate_invite_cache_sync(user_id)
    Shared.invalidate_invite_cache_sync(invite.sender_id)

    # Notify the sender that the invite was accepted
    user = Gamend.Accounts.get_user(user_id)
    user_name = Gamend.Accounts.display_name(user)

    Gamend.Notifications.admin_create_notification(
      user_id,
      invite.sender_id,
      %{
        "title" => "#{user_name} joined #{group.title}",
        "content" => "",
        "metadata" => %{
          "type" => NotificationType.group_invite_accepted(),
          "group_id" => group_id,
          "group_title" => group.title,
          "user_id" => user_id,
          "user_name" => user_name
        }
      }
    )

    # Broadcast so the sender's LiveView refreshes
    Gamend.Broadcast.publish(
      "user:#{invite.sender_id}",
      {:group_invite_accepted, %{group_id: group_id}}
    )

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_group_join, [user_id, group])
    end)
  end

  # ---------------------------------------------------------------------------
  # Invitations list
  # ---------------------------------------------------------------------------

  @doc """
  List pending group invitations for a user.
  """
  @spec list_invitations(Ecto.UUID.t(), keyword()) :: [map()]
  def list_invitations(user_id, opts \\ []) when is_binary(user_id) do
    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 25)

    do_list_invitations(user_id, page, page_size)
  end

  @decorate cacheable(
              key:
                {:group_invites, :list, Shared.invite_cache_version(user_id), user_id, page,
                 page_size},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  defp do_list_invitations(user_id, page, page_size) do
    import Ecto.Query

    from(i in GroupInvite,
      where: i.recipient_id == ^user_id and i.status == ^GroupInviteStatus.pending(),
      join: g in assoc(i, :group),
      join: s in assoc(i, :sender),
      join: r in assoc(i, :recipient),
      order_by: [desc: i.inserted_at, desc: i.id],
      offset: ^((page - 1) * page_size),
      limit: ^page_size,
      preload: [group: g, sender: s, recipient: r]
    )
    |> Repo.all()
    |> Enum.map(&serialize_group_invite/1)
  end

  @doc """
  List group invitations sent by a user.
  """
  @spec list_sent_invitations(Ecto.UUID.t(), keyword()) :: [map()]
  def list_sent_invitations(user_id, opts \\ []) when is_binary(user_id) do
    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 25)

    do_list_sent_invitations(user_id, page, page_size)
  end

  @decorate cacheable(
              key:
                {:group_invites, :list_sent, Shared.invite_cache_version(user_id), user_id, page,
                 page_size},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  defp do_list_sent_invitations(user_id, page, page_size) do
    import Ecto.Query

    from(i in GroupInvite,
      where: i.sender_id == ^user_id and i.status == ^GroupInviteStatus.pending(),
      join: g in assoc(i, :group),
      join: s in assoc(i, :sender),
      join: r in assoc(i, :recipient),
      order_by: [desc: i.inserted_at, desc: i.id],
      offset: ^((page - 1) * page_size),
      limit: ^page_size,
      preload: [group: g, sender: s, recipient: r]
    )
    |> Repo.all()
    |> Enum.map(&serialize_group_invite/1)
  end

  @doc """
  A group's pending invitations, newest first, whoever sent them: what
  those who may invite see on the group's page, to cancel one that should not
  stand. Takes the `invite` permission.
  """
  @spec list_group_invites(Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, [map()]} | {:error, :not_admin}
  def list_group_invites(admin_id, group_id, opts \\ [])
      when is_binary(admin_id) and is_binary(group_id) do
    import Ecto.Query

    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 25)

    if may_invite?(admin_id, group_id) do
      invites =
        from(i in GroupInvite,
          where: i.group_id == ^group_id and i.status == ^GroupInviteStatus.pending(),
          join: g in assoc(i, :group),
          join: s in assoc(i, :sender),
          join: r in assoc(i, :recipient),
          order_by: [desc: i.inserted_at, desc: i.id],
          offset: ^((page - 1) * page_size),
          limit: ^page_size,
          preload: [group: g, sender: s, recipient: r]
        )
        |> Repo.all()
        |> Enum.map(&serialize_group_invite/1)

      {:ok, invites}
    else
      {:error, :not_admin}
    end
  end

  @doc "Count a group's pending invitations."
  @spec count_group_invites(Ecto.UUID.t()) :: non_neg_integer()
  def count_group_invites(group_id) when is_binary(group_id) do
    import Ecto.Query

    from(i in GroupInvite,
      where: i.group_id == ^group_id and i.status == ^GroupInviteStatus.pending(),
      select: count(i.id)
    )
    |> Repo.one()
  end

  @doc """
  Cancel (delete) a pending group invitation: one the current user sent, or
  any of a group they may invite to, as its page lists them
  (`list_group_invites/3`).
  """
  @spec cancel_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
  def cancel_invite(user_id, invite_id)
      when is_binary(user_id) and is_binary(invite_id) do
    case Repo.get(GroupInvite, invite_id) do
      nil ->
        {:error, :not_found}

      %GroupInvite{status: GroupInviteStatus.pending()} = invite ->
        if invite.sender_id == user_id or may_invite?(user_id, invite.group_id),
          do: do_cancel_invite(invite),
          else: {:error, :not_owner}

      _other ->
        {:error, :not_found}
    end
  end

  # Deleted only while still pending: an accept that claimed it first has
  # seated the player, and a second cancel finds nothing to retract.
  defp do_cancel_invite(invite) do
    case Repo.delete_all(
           from(i in GroupInvite,
             where: i.id == ^invite.id and i.status == ^GroupInviteStatus.pending()
           )
         ) do
      {1, _} -> retract_cancelled_invite(invite)
      {0, _} -> {:error, :not_found}
    end
  end

  defp retract_cancelled_invite(invite) do
    Shared.invalidate_invite_cache(invite.sender_id)
    Shared.invalidate_invite_cache(invite.recipient_id)

    # Retract the invite notification
    group = Groups.get_group(invite.group_id)
    group_title = (group && group.title) || ""

    Gamend.Notifications.delete_notification_by(
      invite.sender_id,
      invite.recipient_id,
      "Invited to #{group_title}"
    )

    :ok
  end

  @doc """
  Decline a pending group invite by **invite_id**.
  Only the recipient can decline. The invite is marked as `"declined"`
  (not deleted) so the sender can see the outcome.
  """
  @spec decline_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
  def decline_invite(user_id, invite_id)
      when is_binary(user_id) and is_binary(invite_id) do
    with %GroupInvite{recipient_id: ^user_id, status: GroupInviteStatus.pending()} = invite <-
           Repo.get(GroupInvite, invite_id),
         # Only the decline that moves it tells the sender: an accept that
         # claimed it first has seated the player.
         :ok <- decline_pending(invite) do
      tell_sender_declined(user_id, invite)
    else
      _other -> {:error, :not_found}
    end
  end

  defp tell_sender_declined(user_id, invite) do
    Shared.invalidate_invite_cache(user_id)
    Shared.invalidate_invite_cache(invite.sender_id)

    # Retract the invite notification for the recipient
    group = Groups.get_group(invite.group_id)
    group_title = (group && group.title) || ""

    Gamend.Notifications.delete_notification_by(
      invite.sender_id,
      user_id,
      "Invited to #{group_title}"
    )

    # Notify the sender that the invite was declined
    user = Gamend.Accounts.get_user(user_id)
    user_name = Gamend.Accounts.display_name(user)

    Gamend.Notifications.admin_create_notification(
      user_id,
      invite.sender_id,
      %{
        "title" => "#{user_name} declined #{group_title} invite",
        "content" => "",
        "metadata" => %{
          "type" => "group_invite_declined",
          "group_id" => invite.group_id,
          "group_title" => group_title,
          "user_id" => user_id,
          "user_name" => user_name
        }
      }
    )

    # Notify the sender via PubSub
    Gamend.Broadcast.publish(
      "user:#{invite.sender_id}",
      {:group_invite_declined, %{group_id: invite.group_id, user_id: user_id}}
    )

    :ok
  end

  defp serialize_group_invite(invite) do
    %{
      id: invite.id,
      group_id: invite.group_id,
      group_title: invite.group.title,
      sender_id: invite.sender_id,
      sender_name: Gamend.Accounts.display_name(invite.sender),
      sender_profile_url: User.public_avatar_url(invite.sender) || "",
      recipient_id: invite.recipient_id,
      recipient_name: Gamend.Accounts.display_name(invite.recipient),
      recipient_profile_url: User.public_avatar_url(invite.recipient) || "",
      status: invite.status,
      inserted_at: invite.inserted_at
    }
  end
end
