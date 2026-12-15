defmodule Gamend.ChatTest do
  use Gamend.DataCase

  alias Gamend.AccountsFixtures
  alias Gamend.Chat
  alias Gamend.Chat.Message
  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Repo

  defp create_user, do: AccountsFixtures.unconfirmed_user_fixture()

  defp insert_message(sender, chat_type, chat_ref_id, content) do
    %Message{sender_id: sender.id}
    |> Message.changeset(%{chat_type: chat_type, chat_ref_id: chat_ref_id, content: content})
    |> Repo.insert!()
  end

  defp make_friends(user_a, user_b) do
    {:ok, req} = Friends.create_request(user_a, user_b.id)
    {:ok, _} = Friends.accept_friend_request(req.id, user_b)
  end

  describe "chat notifications" do
    # The notification is written from a background task that drops errors, so
    # a rejected write only shows up as the event never arriving.
    test "a friend DM notifies the recipient" do
      alice = create_user()
      bob = create_user()
      make_friends(alice, bob)
      :ok = Gamend.Notifications.subscribe(bob.id)

      {:ok, _} =
        Chat.send_message(%{user: alice}, %{
          "chat_type" => "friend",
          "chat_ref_id" => bob.id,
          "content" => "hi bob"
        })

      assert_receive {:notification_created, %{metadata: %{"type" => "chat_friend"}}}, 2_000
    end
  end

  describe "friend DM cleanup on user deletion" do
    test "removes friend messages referencing the deleted user (no orphans)" do
      alice = create_user()
      bob = create_user()
      make_friends(alice, bob)

      # chat_ref_id is the *recipient* of a friend DM.
      _to_bob = insert_message(alice, "friend", bob.id, "hi bob")
      from_bob = insert_message(bob, "friend", alice.id, "hi alice")

      {:ok, _} = Gamend.Accounts.delete_user(bob)

      # Messages addressed to bob are cleaned up explicitly (no FK cascade)...
      assert Repo.aggregate(
               from(m in Message, where: m.chat_type == "friend" and m.chat_ref_id == ^bob.id),
               :count
             ) == 0

      # ...and bob's own sent message is gone via the sender_id cascade.
      refute Repo.get(Message, from_bob.id)
    end
  end

  describe "send_message/2" do
    test "a missing or malformed chat id is invalid_chat_ref, for every chat type" do
      user = create_user()

      for chat_type <- ["lobby", "group", "party", "friend"], ref <- [nil, 42] do
        assert {:error, :invalid_chat_ref} =
                 Chat.send_message(%{user: user}, %{
                   "chat_type" => chat_type,
                   "chat_ref_id" => ref,
                   "content" => "hi"
                 })
      end
    end
  end

  describe "update_message/3" do
    test "an edit after the recipient blocked the sender is refused and announces nothing" do
      alice = create_user()
      bob = create_user()
      make_friends(alice, bob)

      {:ok, message} =
        Chat.send_message(%{user: alice}, %{
          "chat_type" => "friend",
          "chat_ref_id" => bob.id,
          "content" => "hi bob"
        })

      {:ok, _} = Friends.block_user(bob, alice.id)
      [low, high] = Enum.sort([alice.id, bob.id])
      :ok = Phoenix.PubSub.subscribe(Gamend.PubSub, "chat:friend:#{low}:#{high}")

      assert {:error, :blocked} =
               Chat.update_message(alice.id, message.id, %{"content" => "edited"})

      refute_receive {:chat_message_updated, _}, 100
      assert Repo.get!(Message, message.id).content == "hi bob"
    end

    test "an edit after leaving the group is refused" do
      owner = create_user()
      member = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "edit-club", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)

      {:ok, message} =
        Chat.send_message(%{user: member}, %{
          "chat_type" => "group",
          "chat_ref_id" => group.id,
          "content" => "hello"
        })

      {:ok, _} = Groups.leave_group(member.id, group.id)

      assert {:error, :not_in_group} =
               Chat.update_message(member.id, message.id, %{"content" => "edited"})
    end
  end

  describe "mark_read/4" do
    test "rejects a message from another group conversation" do
      owner = create_user()
      member = create_user()
      {:ok, group_a} = Groups.create_group(owner.id, %{"title" => "read-a", "type" => "public"})
      {:ok, group_b} = Groups.create_group(owner.id, %{"title" => "read-b", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group_a.id)

      message_b = insert_message(owner, "group", group_b.id, "wrong group")

      assert {:error, :message_not_in_chat} =
               Chat.mark_read(member.id, "group", group_a.id, message_b.id)
    end

    test "tells the reader's own topic, once for each time the cursor moves" do
      reader = create_user()
      friend = create_user()
      make_friends(reader, friend)

      [first, second] =
        for body <- ["1", "2"], do: insert_message(friend, "friend", reader.id, body)

      for id <- [reader.id, friend.id], do: Phoenix.PubSub.subscribe(Gamend.PubSub, "user:#{id}")

      {:ok, _} = Chat.mark_read(reader.id, "friend", friend.id, second.id)

      assert_received {:chat_read, payload}
      assert payload.chat_type == "friend"
      assert payload.chat_ref_id == friend.id
      assert payload.last_read_message_id == second.id

      # The same message again, or an older one: nothing moved, and the answer
      # is where the cursor is.
      for message <- [second, first] do
        {:ok, cursor} = Chat.mark_read(reader.id, "friend", friend.id, message.id)
        assert cursor.last_read_message_id == second.id
      end

      # Subscribed to both users: the sender was told nothing either.
      refute_received {:chat_read, _}
    end

    test "a mark another tab passed while it was written is not told" do
      reader = create_user()
      friend = create_user()
      make_friends(reader, friend)

      [first, second] =
        for body <- ["1", "2"], do: insert_message(friend, "friend", reader.id, body)

      Phoenix.PubSub.subscribe(Gamend.PubSub, "user:#{reader.id}")

      test_pid = self()
      handler = {__MODULE__, :pass_cursor, System.unique_integer()}

      # The other tab marks the newer message between this one's read of the
      # cursor and its write.
      :telemetry.attach(
        handler,
        [:gamend, :repo, :query],
        fn _event, _measurements, meta, _config ->
          if self() == test_pid and meta[:source] == "chat_read_cursors" and
               String.starts_with?(meta[:query], "SELECT") and !Process.get(:cursor_passed) do
            Process.put(:cursor_passed, true)
            {:ok, _} = Chat.mark_read(reader.id, "friend", friend.id, second.id)
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      {:ok, cursor} = Chat.mark_read(reader.id, "friend", friend.id, first.id)

      assert Process.get(:cursor_passed)
      assert cursor.last_read_message_id == second.id
      assert_received {:chat_read, payload}
      assert payload.last_read_message_id == second.id
      refute_received {:chat_read, _}
    end

    test "moves on from a message that was deleted since" do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "read-on", "type" => "public"})
      [read, unread] = for body <- ["1", "2"], do: insert_message(owner, "group", group.id, body)

      {:ok, _} = Chat.mark_read(owner.id, "group", group.id, read.id)
      Repo.delete_all(from m in Message, where: m.id == ^read.id)
      assert is_nil(Chat.get_read_cursor(owner.id, "group", group.id).last_read_message_id)

      {:ok, _} = Chat.mark_read(owner.id, "group", group.id, unread.id)
      assert Chat.get_read_cursor(owner.id, "group", group.id).last_read_message_id == unread.id
    end

    test "marking read a message deleted as it is validated answers message_not_found" do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "read-gone", "type" => "public"})
      message = insert_message(owner, "group", group.id, "about to go")

      test_pid = self()
      handler = {__MODULE__, :delete_message_after_read, System.unique_integer()}

      :telemetry.attach(
        handler,
        [:gamend, :repo, :query],
        fn _event, _measurements, meta, _config ->
          if self() == test_pid and meta[:source] == "chat_messages" and
               String.starts_with?(meta[:query], "SELECT") and !Process.get(:message_deleted) do
            Process.put(:message_deleted, true)
            Repo.delete_all(from m in Message, where: m.id == ^message.id)
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      result = Chat.mark_read(owner.id, "group", group.id, message.id)

      assert Process.get(:message_deleted)
      assert result == {:error, :message_not_found}
      assert is_nil(Chat.get_read_cursor(owner.id, "group", group.id))
    end
  end

  describe "count_unread_friends_batch/2" do
    test "counts unread DMs per friend with read cursors" do
      user = create_user()
      friend_a = create_user()
      friend_b = create_user()
      make_friends(user, friend_a)
      make_friends(user, friend_b)

      first_a = insert_message(friend_a, "friend", user.id, "a1")
      _second_a = insert_message(friend_a, "friend", user.id, "a2")
      _first_b = insert_message(friend_b, "friend", user.id, "b1")

      assert {:ok, _cursor} = Chat.mark_read(user.id, "friend", friend_a.id, first_a.id)

      assert Chat.count_unread_friends_batch(user.id, [friend_a.id, friend_b.id]) == %{
               friend_a.id => 1,
               friend_b.id => 1
             }
    end
  end

  describe "count_unread_groups_batch/2" do
    test "counts unread group messages with read cursors" do
      owner = create_user()
      member = create_user()
      {:ok, group_a} = Groups.create_group(owner.id, %{"title" => "unread-a", "type" => "public"})
      {:ok, group_b} = Groups.create_group(owner.id, %{"title" => "unread-b", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group_a.id)
      {:ok, _} = Groups.join_group(member.id, group_b.id)

      first_a = insert_message(owner, "group", group_a.id, "a1")
      _second_a = insert_message(owner, "group", group_a.id, "a2")
      _first_b = insert_message(owner, "group", group_b.id, "b1")

      assert {:ok, _cursor} = Chat.mark_read(member.id, "group", group_a.id, first_a.id)

      assert Chat.count_unread_groups_batch(member.id, [group_a.id, group_b.id]) == %{
               group_a.id => 1,
               group_b.id => 1
             }
    end
  end
end
