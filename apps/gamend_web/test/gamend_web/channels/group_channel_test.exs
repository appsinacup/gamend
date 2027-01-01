defmodule GamendWeb.GroupChannelTest do
  @moduledoc """
  What a group's own channel and the public group list say about join requests,
  visibility and deletion.
  """
  use ExUnit.Case, async: false

  import Phoenix.ChannelTest

  alias Gamend.AccountsFixtures
  alias Gamend.Groups
  alias GamendWeb.Auth.Guardian
  alias GamendWeb.UserSocket

  @endpoint GamendWeb.Endpoint

  setup tags do
    Gamend.DataCase.setup_sandbox(tags)
    :ok
  end

  defp user, do: AccountsFixtures.user_fixture()

  # Joined, and past what the join sends.
  defp join_as(user, topic) do
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    {:ok, _reply, socket} = subscribe_and_join(socket, topic, %{})
    Process.unlink(socket.channel_pid)
    _ = :sys.get_state(socket.channel_pid)
    socket
  end

  defp group(owner, type) do
    {:ok, group} =
      Groups.create_group(owner.id, %{
        "title" => "Group #{System.unique_integer([:positive])}",
        "type" => type
      })

    group
  end

  defp befriend(a, b) do
    {:ok, request} = Gamend.Friends.create_request(a.id, b.id)
    {:ok, _} = Gamend.Friends.accept_friend_request(request.id, b)
  end

  defp add_member(group, owner) do
    member = user()
    {:ok, request} = Groups.request_join(member.id, group.id)
    {:ok, _} = Groups.approve_join_request(owner.id, request.id)
    member
  end

  test "a join request and its cancel reach the group's admins" do
    owner = user()
    group = group(owner, "private")
    join_as(owner, "group:#{group.id}")
    asking = user()
    asking_id = asking.id

    {:ok, request} = Groups.request_join(asking.id, group.id)
    assert_push "join_request_created", %{user_id: ^asking_id}

    {:ok, _} = Groups.cancel_join_request(asking.id, request.id)
    assert_push "join_request_cancelled", %{user_id: ^asking_id}
  end

  test "a member hears of requests only while they are an admin" do
    owner = user()
    group = group(owner, "private")
    member = add_member(group, owner)
    socket = join_as(member, "group:#{group.id}")

    {:ok, _} = Groups.request_join(user().id, group.id)
    _ = :sys.get_state(socket.channel_pid)
    refute_push "join_request_created", _

    {:ok, _} = Groups.promote_member(owner.id, group.id, member.id)
    {:ok, _} = Groups.request_join(user().id, group.id)
    assert_push "join_request_created", _

    {:ok, _} = Groups.demote_member(owner.id, group.id, member.id)
    {:ok, _} = Groups.request_join(user().id, group.id)
    refute_push "join_request_created", _
  end

  test "a role change is told to the group, and brings its requests with it" do
    Gamend.GroupRolesFixtures.declare_group_roles()
    owner = user()
    group = group(owner, "private")
    member = add_member(group, owner)
    member_id = member.id
    join_as(member, "group:#{group.id}")

    {:ok, _} = Groups.set_member_role(owner.id, group.id, member.id, "vice_leader")
    assert_push "member_role_changed", %{user_id: ^member_id, role: "vice_leader"}
    refute_push "member_promoted", _

    {:ok, _} = Groups.request_join(user().id, group.id)
    assert_push "join_request_created", _

    {:ok, _} = Groups.promote_member(owner.id, group.id, member.id)
    assert_push "member_promoted", %{user_id: ^member_id}
    assert_push "member_role_changed", %{user_id: ^member_id, role: "admin"}
  end

  test "deleting the group is told to its members and closes the channel" do
    owner = user()
    group = group(owner, "private")
    id = group.id
    socket = join_as(add_member(group, owner), "group:#{id}")
    ref = Process.monitor(socket.channel_pid)

    {:ok, _} = Groups.delete_group(owner.id, id)
    assert_push "deleted", %{id: ^id}
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}
  end

  describe "the public list" do
    test "never mentions a hidden group, its deletion included" do
      owner = user()
      join_as(user(), "groups")

      hidden = group(owner, "hidden")
      {:ok, _} = Groups.update_group(owner.id, hidden.id, %{"description" => "still secret"})
      {:ok, _} = Groups.delete_group(owner.id, hidden.id)

      # A hidden group whose last member leaves goes the other way.
      emptied = group(owner, "hidden")
      {:ok, _} = Groups.leave_group(owner.id, emptied.id)

      for event <- ["group_created", "group_updated", "group_deleted"], do: refute_push(^event, _)
    end

    test "a group made hidden leaves it, and one made visible joins it" do
      owner = user()
      join_as(user(), "groups")
      group = group(owner, "public")
      id = group.id
      assert_push "group_created", %{id: ^id}

      {:ok, _} = Groups.update_group(owner.id, id, %{"type" => "hidden"})
      assert_push "group_deleted", %{id: ^id}

      {:ok, _} = Groups.update_group(owner.id, id, %{"type" => "public"})
      assert_push "group_created", %{id: ^id}

      {:ok, _} = Groups.delete_group(owner.id, id)
      assert_push "group_deleted", %{id: ^id}
    end
  end

  test "a declined invite reaches whoever sent it" do
    owner = user()
    group = group(owner, "private")
    invited = user()
    [id, invited_id] = [group.id, invited.id]
    befriend(owner, invited)
    join_as(owner, "user:#{owner.id}")

    {:ok, _} = Groups.invite_to_group(owner.id, id, invited.id)
    [invite] = Groups.list_invitations(invited.id)
    :ok = Groups.decline_invite(invited.id, invite.id)

    assert_push "group_invite_declined", %{group_id: ^id, user_id: ^invited_id}
  end

  test "reading a chat on one device is told to the reader's others, and to no one else" do
    [reader, sender] = [user(), user()]
    befriend(sender, reader)

    {:ok, message} =
      Gamend.Chat.send_message(%{user: sender}, %{
        "chat_type" => "friend",
        "chat_ref_id" => reader.id,
        "content" => "hi"
      })

    join_as(sender, "user:#{sender.id}")
    {:ok, _} = Gamend.Chat.mark_read(reader.id, "friend", sender.id, message.id)
    refute_push "chat_read", _

    join_as(reader, "user:#{reader.id}")

    {:ok, next} =
      Gamend.Chat.send_message(%{user: sender}, %{
        "chat_type" => "friend",
        "chat_ref_id" => reader.id,
        "content" => "again"
      })

    {:ok, _} = Gamend.Chat.mark_read(reader.id, "friend", sender.id, next.id)
    assert_push "chat_read", payload

    assert payload == %{
             chat_type: "friend",
             chat_ref_id: sender.id,
             last_read_message_id: next.id
           }
  end
end
