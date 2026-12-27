defmodule Gamend.Hooks.BeforeWriteHooksTest do
  @moduledoc """
  The gates on the server's own writes: each runs before its write, may refuse
  it, and (where it says so) may change it. The leaving and blocking ones run
  first and cannot refuse.
  """
  use Gamend.DataCase, async: false

  alias Gamend.Accounts.GuestMerge
  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Bans
  alias Gamend.Economy
  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Inventory
  alias Gamend.KV
  alias Gamend.Leaderboards
  alias Gamend.Lobbies
  alias Gamend.Matchmaking
  alias Gamend.Matchmaking.Worker
  alias Gamend.Parties

  # Every gate tells the test of its call, then answers with the test's
  # function for it, or allows.
  defmodule Hook do
    use Gamend.Hooks

    @gates [
      before_wallet_change: 2,
      before_inventory_change: 2,
      before_score_submit: 2,
      before_kv_put: 2,
      before_kv_delete: 2,
      before_friend_request: 2,
      before_friend_block: 2,
      before_ban_create: 1,
      before_ban_lift: 1,
      before_group_leave: 2,
      before_party_leave: 2,
      before_matchmaking_matched: 2
    ]

    def gates, do: Keyword.keys(@gates)

    for {name, arity} <- @gates do
      args = Macro.generate_arguments(arity, __MODULE__)
      @impl true
      def unquote(name)(unquote_splicing(args)), do: answer(unquote(name), unquote(args))
    end

    defp answer(name, args) do
      %{pid: pid, answers: answers} = Application.get_env(:gamend_core, :gate_test)
      send(pid, {name, args})
      apply(Map.get(answers, name, fn _args -> :ok end), [args])
    end
  end

  setup do
    orig = Application.fetch_env(:gamend_core, :hooks_module)
    Application.put_env(:gamend_core, :hooks_module, Hook)
    answer(%{})

    on_exit(fn ->
      Application.delete_env(:gamend_core, :gate_test)

      case orig do
        {:ok, mod} -> Application.put_env(:gamend_core, :hooks_module, mod)
        :error -> Application.delete_env(:gamend_core, :hooks_module)
      end
    end)

    # The first account is an admin, whom nobody can ban.
    _admin = AccountsFixtures.user_fixture()
    %{user: AccountsFixtures.user_fixture()}
  end

  defp answer(answers),
    do: Application.put_env(:gamend_core, :gate_test, %{pid: self(), answers: Map.new(answers)})

  defp refuse(name), do: answer(%{name => fn _args -> {:error, :no} end})

  test "no gate is callable by a client" do
    internal = Gamend.Hooks.internal_hooks()
    for name <- Hook.gates(), do: assert(MapSet.member?(internal, name), "#{name}")
  end

  describe "before_wallet_change" do
    test "sees the change, and a bare :ok allows it", %{user: user} do
      assert {:ok, 5} = Economy.grant(user.id, "gold", 5, reason: "gift", metadata: %{"a" => 1})
      id = user.id

      assert_received {:before_wallet_change,
                       [
                         ^id,
                         %{
                           "currency" => "gold",
                           "delta" => 5,
                           "reason" => "gift",
                           "metadata" => %{"a" => 1}
                         }
                       ]}
    end

    test "refuses a grant and a spend, writing nothing", %{user: user} do
      {:ok, 10} = Economy.grant(user.id, "gold", 10)
      refuse(:before_wallet_change)

      assert {:error, {:hook_rejected, :no}} = Economy.grant(user.id, "gold", 5)
      assert {:error, {:hook_rejected, :no}} = Economy.spend(user.id, "gold", 5)
      assert Economy.balance(user.id, "gold") == 10
      assert Economy.count_ledger(user_id: user.id) == 1
    end

    test "changes the amount, down to nothing, but never its sign", %{user: user} do
      change = fn delta ->
        answer(before_wallet_change: fn [_, change] -> {:ok, %{change | "delta" => delta}} end)
      end

      change.(20)
      assert {:ok, 20} = Economy.grant(user.id, "gold", 10)
      change.(0)
      assert {:ok, 20} = Economy.grant(user.id, "gold", 10)
      assert Economy.count_ledger(user_id: user.id) == 1
      change.(-5)
      assert {:error, {:hook_rejected, :invalid_change}} = Economy.grant(user.id, "gold", 10)
      change.(5)
      assert {:error, {:hook_rejected, :invalid_change}} = Economy.spend(user.id, "gold", 10)
      change.(-30)
      assert {:error, :insufficient_funds} = Economy.spend(user.id, "gold", 1)
      assert Economy.balance(user.id, "gold") == 20
    end

    test "takes nil metadata as none, asked or not", %{user: user} do
      for opts <- [[], [skip_hooks: true]] do
        opts = [metadata: nil, reason: :gift] ++ opts
        assert {:ok, _} = Economy.grant(user.id, "gold", 5, opts)
        assert {:ok, _} = Inventory.grant_item(user.id, "potion", 1, opts)
      end

      assert [%{metadata: wallet}, %{metadata: wallet}] = Economy.list_ledger(user_id: user.id)
      assert [%{metadata: item}, %{metadata: item}] = Inventory.list_ledger(user_id: user.id)
      assert {wallet, item} == {%{}, %{}}
      assert_received {:before_wallet_change, [_, %{"metadata" => metadata}]}
      assert metadata == %{}
    end

    test "is not asked for a replay or with skip_hooks", %{user: user} do
      {:ok, 5} = Economy.grant(user.id, "gold", 5, idempotency_key: "once")
      assert_received {:before_wallet_change, _}
      refuse(:before_wallet_change)
      assert {:ok, 5} = Economy.grant(user.id, "gold", 5, idempotency_key: "once")
      assert {:ok, 6} = Economy.grant(user.id, "gold", 1, skip_hooks: true)
      refute_received {:before_wallet_change, _}
    end
  end

  test "before_inventory_change refuses and changes a stack", %{user: user} do
    answer(before_inventory_change: fn [_, change] -> {:ok, %{change | "delta" => 6}} end)
    assert {:ok, 6} = Inventory.grant_item(user.id, "potion", 3)
    assert_received {:before_inventory_change, [_, %{"item" => "potion", "delta" => 3}]}

    refuse(:before_inventory_change)
    assert {:error, {:hook_rejected, :no}} = Inventory.consume_item(user.id, "potion", 1)
    assert Inventory.quantity(user.id, "potion") == 6
  end

  test "a guest merge moves everything whatever the gates say" do
    guest = AccountsFixtures.unconfirmed_user_fixture()
    guest = guest |> Ecto.Changeset.change(email: nil) |> Repo.update!()
    assert User.anonymous?(guest)
    account = AccountsFixtures.user_fixture()
    {:ok, _} = Economy.grant(guest.id, "gold", 7)
    {:ok, _} = Inventory.grant_item(guest.id, "potion", 2)
    {:ok, _} = KV.put("save", %{"level" => 3}, %{}, user_id: guest.id)

    no = fn _args -> {:error, :no} end

    answer(
      before_wallet_change: no,
      before_inventory_change: no,
      before_kv_put: no,
      before_kv_delete: no
    )

    assert :ok = GuestMerge.merge(guest, account)
    assert Economy.balance(account.id, "gold") == 7
    assert Inventory.quantity(account.id, "potion") == 2
    assert {:ok, %{value: %{"level" => 3}}} = KV.get("save", user_id: account.id)
    assert :error = KV.get("save", user_id: guest.id)
  end

  describe "before_score_submit" do
    setup do
      {:ok, board} =
        Leaderboards.create_leaderboard(%{
          slug: "gate_#{System.unique_integer([:positive])}",
          title: "Gate",
          operator: :set,
          sort_order: :desc
        })

      %{board: board}
    end

    test "changes a score, for a player and a label", %{board: board, user: user} do
      answer(before_score_submit: fn [_, attrs] -> {:ok, %{attrs | "score" => 1}} end)
      assert {:ok, %{score: 1}} = Leaderboards.submit_score(board.id, user.id, 99, %{}, key: "k")
      id = user.id

      assert_received {:before_score_submit,
                       [%{id: _}, %{"user_id" => ^id, "key" => "k", "score" => 99}]}

      assert {:ok, %{score: 1}} = Leaderboards.submit_label_score(board.id, "red", 99)
      assert_received {:before_score_submit, [_, %{"label" => "red"}]}
    end

    test "refuses one, and one that is not a number", %{board: board, user: user} do
      refuse(:before_score_submit)
      assert {:error, {:hook_rejected, :no}} = Leaderboards.submit_score(board.id, user.id, 9)
      answer(before_score_submit: fn [_, attrs] -> {:ok, %{attrs | "score" => "9"}} end)

      assert {:error, {:hook_rejected, :invalid_score}} =
               Leaderboards.submit_score(board.id, user.id, 9)

      assert Leaderboards.count_records(board.id) == 0
    end
  end

  describe "before_kv_put and before_kv_delete" do
    test "change what every write stores", %{user: user} do
      stamp = fn [_key, entry] -> {:ok, put_in(entry, ["value", "stamped"], true)} end
      answer(before_kv_put: stamp)

      assert {:ok, _} = KV.put("a", %{"n" => 1}, %{}, user_id: user.id)
      id = user.id
      assert_received {:before_kv_put, ["a", %{"user_id" => ^id, "lobby_id" => nil}]}
      assert {:ok, %{value: %{"n" => 1, "stamped" => true}}} = KV.get("a", user_id: user.id)

      assert {:ok, entry} = KV.create_entry(%{key: "b", value: %{"n" => 1}, metadata: %{}})
      assert entry.value == %{"n" => 1, "stamped" => true}
      assert {:ok, entry} = KV.update_entry(entry.id, %{value: %{"n" => 2}})
      assert entry.value == %{"n" => 2, "stamped" => true}
    end

    test "refuse every write, and skip_hooks does not ask" do
      {:ok, entry} = KV.create_entry(%{key: "a", value: %{"n" => 1}, metadata: %{}})
      no = fn _args -> {:error, :no} end
      answer(before_kv_put: no, before_kv_delete: no)

      refused = {:error, {:hook_rejected, :no}}
      assert KV.put("a", %{"n" => 2}) == refused
      assert KV.create_entry(%{key: "b", value: %{}, metadata: %{}}) == refused
      assert KV.update_entry(entry.id, %{value: %{"n" => 2}}) == refused
      assert KV.delete("a") == refused
      assert KV.delete_entry(entry.id) == refused
      assert {:ok, %{value: %{"n" => 1}}} = KV.get("a")

      assert {:ok, _} = KV.put("a", %{"n" => 3}, %{}, skip_hooks: true)
      assert :ok = KV.delete("a", skip_hooks: true)
      assert :error = KV.get("a")
    end

    test "an invalid entry is refused before anyone is asked" do
      assert {:error, %Ecto.Changeset{}} = KV.create_entry(%{key: "", value: %{}})
      refute_received {:before_kv_put, _}
    end
  end

  describe "friends" do
    test "before_friend_request refuses", %{user: user} do
      other = AccountsFixtures.user_fixture()
      refuse(:before_friend_request)
      assert {:error, {:hook_rejected, :no}} = Friends.create_request(user, other.id)
      assert_received {:before_friend_request, [from, to]}
      assert {from, to} == {user.id, other.id}
      answer(%{})
      assert {:ok, %{status: "pending"}} = Friends.create_request(user, other.id)
    end

    test "before_friend_block is told of both ways to block and refuses neither", %{user: user} do
      [other, third] = for _ <- 1..2, do: AccountsFixtures.user_fixture()
      {:ok, request} = Friends.create_request(third, user.id)
      refuse(:before_friend_block)

      assert {:ok, %{status: "blocked"}} = Friends.block_user(user, other.id)
      assert_received {:before_friend_block, args}
      assert args == [user.id, other.id]

      assert {:ok, %{status: "blocked"}} = Friends.block_friend_request(request.id, user)
      assert_received {:before_friend_block, args}
      assert args == [user.id, third.id]
    end
  end

  describe "bans" do
    test "before_ban_create refuses, a mute too", %{user: user} do
      refuse(:before_ban_create)
      assert {:error, {:hook_rejected, :no}} = Bans.ban(:account, user.id)
      assert {:error, {:hook_rejected, :no}} = Gamend.Chat.mute_user(user.id, "global", nil)
      refute Bans.banned?(:account, user.id)
    end

    test "before_ban_create changes the end and the reason, not the target", %{user: user} do
      ends = DateTime.add(DateTime.utc_now(:second), 60)

      answer(
        before_ban_create: fn [attrs] ->
          {:ok, %{attrs | "expires_at" => ends, "reason" => "softer", "subject" => "x"}}
        end
      )

      assert {:ok, ban} = Bans.ban(:account, user.id, reason: "harsh", source: :plugin)
      assert {ban.subject, ban.expires_at, ban.reason} == {user.id, ends, "softer"}
      assert_received {:before_ban_create, [attrs]}
      assert %{"kind" => :account, "source" => :plugin, "reason" => "harsh", "by" => nil} = attrs
    end

    test "before_ban_lift refuses, and hears only of a ban in force", %{user: user} do
      assert {:ok, []} = Bans.lift(:account, user.id)
      refute_received {:before_ban_lift, _}

      {:ok, ban} = Bans.ban(:account, user.id)
      refuse(:before_ban_lift)
      assert {:error, {:hook_rejected, :no}} = Bans.lift_ban(ban)
      assert Bans.banned?(:account, user.id)
      answer(%{})
      assert {:ok, [_]} = Bans.lift_ban(ban)
      refute Bans.banned?(:account, user.id)
    end
  end

  test "before_group_leave runs while still a member, and cannot refuse", %{user: user} do
    {:ok, group} = Groups.create_group(user.id, %{"title" => "Gate", "type" => "public"})
    member = AccountsFixtures.user_fixture()
    {:ok, _} = Groups.join_group(member.id, group.id)
    test = self()

    answer(
      before_group_leave: fn [user_id, group_id] ->
        send(test, {:member?, Groups.member?(group_id, user_id)})
        {:error, :no}
      end
    )

    assert {:ok, _} = Groups.leave_group(member.id, group.id)
    assert_received {:member?, true}
    refute Groups.member?(group.id, member.id)

    assert {:error, :not_member} = Groups.leave_group(member.id, group.id)
    refute_received {:member?, _}
  end

  test "before_party_leave runs first, and cannot refuse", %{user: user} do
    {:ok, party} = Parties.create_party(user, %{max_size: 2})
    refuse(:before_party_leave)
    assert {:ok, _} = user |> Repo.reload!() |> Parties.leave_party()
    assert_received {:before_party_leave, [%{id: user_id}, %{id: party_id}]}
    assert {user_id, party_id} == {user.id, party.id}
    assert Repo.reload!(user).party_id == nil
  end

  describe "before_matchmaking_matched" do
    defp player do
      AccountsFixtures.unconfirmed_user_fixture()
      |> Ecto.Changeset.change(is_online: true)
      |> Repo.update!()
    end

    test "runs with the players seated, unable to queue, and before match_found" do
      players = [one, _two] = [player(), player()]
      Phoenix.PubSub.subscribe(Gamend.PubSub, "matchmaking:user:#{one.id}")
      for p <- players, do: {:ok, _} = Matchmaking.join(p, %{"m" => "duel"}, 2, 2)
      test = self()

      answer(
        before_matchmaking_matched: fn [tickets, lobby_id] ->
          seated = for t <- tickets, do: Repo.get!(User, t.user_id).lobby_id
          again = Matchmaking.join(Repo.reload!(one), %{"m" => "duel"}, 2, 2)
          send(test, {:during, seated == [lobby_id, lobby_id], again})
          send(test, :hook_done)
          {:error, :ignored}
        end
      )

      assert Worker.sweep() == 1
      assert_received {:during, true, {:error, :already_queued}}

      # In the order this process heard them: the hook ended, then the match
      # was announced.
      {:messages, heard} = Process.info(self(), :messages)
      found = Enum.find_index(heard, &match?({:matchmaking_event, "match_found", _}, &1))
      assert is_integer(found)
      assert Enum.find_index(heard, &(&1 == :hook_done)) < found

      # Released once the match is announced.
      assert {:ok, _} = Matchmaking.join(Repo.reload!(one), %{"m" => "duel"}, 2, 2)
    end

    test "a lobby deleted meanwhile puts the players back in the queue" do
      players = [one, _two] = [player(), player()]
      Phoenix.PubSub.subscribe(Gamend.PubSub, "matchmaking:user:#{one.id}")
      for p <- players, do: {:ok, _} = Matchmaking.join(p, %{"m" => "duel"}, 2, 2)

      answer(
        before_matchmaking_matched: fn [_tickets, lobby_id] ->
          lobby_id |> Lobbies.get_lobby() |> Lobbies.delete_lobby()
        end
      )

      assert Worker.sweep() == 0
      refute_received {:matchmaking_event, "match_found", _}
      assert Matchmaking.stats().queued == 2
    end
  end
end
