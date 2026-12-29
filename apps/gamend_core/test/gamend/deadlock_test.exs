defmodule Gamend.DeadlockTest do
  @moduledoc """
  Two transactions that each hold a row the other waits for: Postgres kills
  one of them (`40P01`), which its caller sees as a crash.

  Each test puts the two in that position on purpose. One racer takes its
  first row and waits until the other is blocked, then takes its second. Only
  Postgres locks rows, so there is nothing to run on SQLite.
  """

  use Gamend.RaceCase

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.AfterCommit
  alias Gamend.Economy
  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Groups.Group
  alias Gamend.Lobbies
  alias Gamend.Lock
  alias Gamend.Notifications
  alias Gamend.Notifications.Notification
  alias Gamend.Payments
  alias Gamend.Payments.Product
  alias Gamend.Payments.Purchase
  alias Gamend.Payments.StripePlanChange
  alias Gamend.Results
  alias Gamend.Tournaments
  alias Gamend.Tournaments.Tournament

  if Application.compile_env(:gamend_core, [Gamend.Repo, :adapter]) != Ecto.Adapters.Postgres do
    @moduletag skip: "SQLite has no row locks"
  end

  defp user do
    user = unboxed(fn -> AccountsFixtures.user_fixture() end)
    cleanup(fn -> Repo.delete_all(from u in User, where: u.id == ^user.id) end)
    user
  end

  # `first` runs in a transaction, then `other` starts; once `other` is
  # blocked (or has had a second to finish) `second` runs in the same
  # transaction.
  defp cross(first, second, other) do
    held = :atomics.new(1, [])

    race([
      fn ->
        AfterCommit.transaction(fn ->
          taken = first.()
          :atomics.put(held, 1, 1)
          wait_until_blocked()
          second.(taken)
        end)
      end,
      fn ->
        wait_until(fn -> :atomics.get(held, 1) == 1 end)
        other.()
      end
    ])
  end

  defp wait_until_blocked do
    wait_until(fn ->
      %{rows: [[blocked]]} =
        Repo.query!("""
        SELECT count(*) FROM pg_stat_activity
        WHERE datname = current_database() AND wait_event_type = 'Lock'
        """)

      blocked > 0
    end)
  end

  defp wait_until(condition, tries \\ 100)
  defp wait_until(_condition, 0), do: :ok

  defp wait_until(condition, tries) do
    unless condition.() do
      Process.sleep(10)
      wait_until(condition, tries - 1)
    end
  end

  test "deleting a player whose results are being finished (issue 122)" do
    user = user()
    {:ok, result} = unboxed(fn -> Results.start(user.id, "duel") end)

    [finished, deleted] =
      cross(
        fn -> {:ok, _} = Results.record(result, "forfeit", 1) end,
        fn _ -> Results.finish(result) end,
        fn -> Accounts.delete_user(user) end
      )

    assert {:ok, {:ok, %{status: "ended"}}} = finished
    assert {:ok, %User{}} = deleted
    assert unboxed(fn -> Repo.get(User, user.id) end) == nil
  end

  test "deleting a player who is being paid" do
    user = user()
    {:ok, _} = unboxed(fn -> Economy.grant(user.id, "gold", 5) end)

    [paid, deleted] =
      cross(
        fn ->
          Repo.update_all(from(w in Economy.Wallet, where: w.user_id == ^user.id),
            inc: [balance: 1]
          )
        end,
        fn _ -> Economy.grant(user.id, "gold", 5) end,
        fn -> Accounts.delete_user(user) end
      )

    assert {:ok, {:ok, 11}} = paid
    assert {:ok, %User{}} = deleted
  end

  test "the last player leaving a lobby while its state is written twice" do
    user = user()
    {:ok, lobby} = unboxed(fn -> Lobbies.create_lobby(%{title: "dl", host_id: user.id}) end)
    put = &Gamend.KV.put("dl", %{"n" => &1}, %{}, lobby_id: lobby.id, skip_hooks: true)
    {:ok, _} = unboxed(fn -> put.(0) end)

    [written, left] =
      cross(
        fn -> {:ok, _} = put.(1) end,
        fn _ -> put.(2) end,
        fn -> Lobbies.leave_lobby(user) end
      )

    assert {:ok, {:ok, _entry}} = written
    assert {:ok, _} = left
    assert unboxed(fn -> Repo.get(Lobbies.Lobby, lobby.id) end) == nil
  end

  test "friends deleted all at once" do
    users = for _ <- 1..6, do: user()

    unboxed(fn ->
      for a <- users, b <- users, a.id < b.id do
        {:ok, friendship} = Friends.create_request(a.id, b.id)
        {:ok, _} = Friends.accept_friend_request(friendship.id, b)
      end
    end)

    results = users |> Enum.map(fn user -> fn -> Accounts.delete_user(user) end end) |> race()
    assert Enum.all?(results, &match?({:ok, %User{}}, &1)), inspect(results)
  end

  test "two admins of the same groups deleted at once" do
    [a, b, c] = for _ <- 1..3, do: user()

    groups =
      unboxed(fn ->
        for n <- 1..8 do
          # Each of the two joins half of the groups first, so their
          # memberships are read in different orders.
          {first, second} = if rem(n, 2) == 0, do: {a, b}, else: {b, a}
          title = "dl #{System.unique_integer([:positive])}"
          {:ok, group} = Groups.create_group(first.id, %{"title" => title})
          for user <- [second, c], do: {:ok, _} = Groups.join_group(user.id, group.id)
          {:ok, _} = Groups.promote_member(first.id, group.id, second.id)
          group
        end
      end)

    ids = Enum.map(groups, & &1.id)
    cleanup(fn -> Repo.delete_all(from g in Group, where: g.id in ^ids) end)

    results =
      race([
        fn -> Groups.handle_user_deletion(a.id) end,
        fn -> Groups.handle_user_deletion(b.id) end
      ])

    assert results == [:ok, :ok]

    # The one left leads every group.
    for id <- ids do
      assert [%{user_id: user_id, role: "admin"}] =
               unboxed(fn -> Groups.get_group_members(id) end)

      assert user_id == c.id
    end
  end

  test "rows marked read while another write holds the first of them" do
    [user, sender] = [user(), user()]

    # The newer id stored first, so a scan meets the rows in the wrong order.
    [low, high] = Enum.sort([Gamend.UUIDv7.generate(), Gamend.UUIDv7.generate()])

    unboxed(fn ->
      for id <- [high, low] do
        Repo.insert!(%Notification{
          id: id,
          sender_id: sender.id,
          recipient_id: user.id,
          title: "dl #{id}"
        })
      end
    end)

    touch = fn id ->
      Repo.update_all(from(n in Notification, where: n.id == ^id), set: [content: "x"])
    end

    [touched, read] =
      cross(
        fn -> touch.(low) end,
        fn _ -> touch.(high) end,
        fn -> Notifications.mark_notifications_read(user.id, [high, low]) end
      )

    assert {:ok, {1, _}} = touched
    assert {2, 0} = read
  end

  test "a match's metadata written while its feeder gives it a bye" do
    users = for _ <- 1..4, do: user()
    {tournament, [first, second], final} = unboxed(fn -> bracket_of(users) end)
    cleanup(fn -> Repo.delete_all(from t in Tournament, where: t.id == ^tournament.id) end)
    {:ok, _} = unboxed(fn -> Tournaments.resolve_match(first.id, :no_winner) end)

    [written, resolved] =
      cross(
        fn -> Lock.serialize(:tournament_match, final.id, fn -> :locked end) end,
        fn _ -> Tournaments.update_match_metadata(final.id, %{"seed" => 1}) end,
        fn -> Tournaments.resolve_match(second.id, second.a_entry_id) end
      )

    assert {:ok, {:ok, _}} = written
    assert {:ok, _} = resolved

    final = unboxed(fn -> Repo.get(Tournaments.Match, final.id) end)
    assert %{"seed" => 1, "bye" => true} = final.metadata
    assert final.winner_entry_id == second.a_entry_id
  end

  test "a plan change and a refund of one subscription" do
    user = user()
    [small, large] = unboxed(fn -> for name <- ["small", "large"], do: plan(name) end)

    purchase =
      unboxed(fn ->
        {:ok, purchase} = Payments.create_purchase(user, small)
        {:ok, purchase} = Payments.fulfill_purchase(purchase)
        purchase
      end)

    cleanup(fn ->
      Repo.delete_all(from p in Purchase, where: p.id == ^purchase.id)
      Repo.delete_all(from p in Product, where: p.id in ^[small.product_id, large.product_id])
    end)

    subscription = %{"items" => %{"data" => [%{"price" => %{"id" => large.external_id}}]}}

    [refunded, moved] =
      cross(
        fn ->
          Repo.one!(Repo.lock_rows(from(p in Purchase, where: p.id == ^purchase.id), :update))
        end,
        fn _ -> Payments.revoke_purchase(purchase, %{"status" => "refunded"}) end,
        fn -> StripePlanChange.follow(purchase, subscription) end
      )

    assert {:ok, {:ok, %Purchase{status: "refunded"}}} = refunded
    assert {:ok, %Purchase{} = moved} = moved
    assert moved.product_id == large.product_id
    # Made from the row as the refund left it.
    assert moved.status == "refunded"
  end

  defp plan(name) do
    n = System.unique_integer([:positive])

    {:ok, product} =
      Payments.create_product(%{
        sku: "dl_#{name}_#{n}",
        title: name,
        kind: "subscription",
        entitlement_key: "dl_#{name}_#{n}",
        grant_config: %{"duration_seconds" => 86_400}
      })

    {:ok, provider_product} =
      Payments.create_provider_product(%{
        product_id: product.id,
        provider: "stripe",
        external_id: "price_#{name}_#{n}",
        currency: "usd",
        unit_amount: 100
      })

    provider_product
  end

  defp bracket_of(users) do
    {:ok, tournament} =
      Tournaments.create_tournament(%{
        slug: "dl-cup-#{System.unique_integer([:positive])}",
        title: "Deadlock Cup",
        starts_at: DateTime.add(DateTime.utc_now(:second), 3600),
        round_window_sec: 600,
        bracket_size: 4
      })

    for user <- users,
        do: {:ok, _} = Tournaments.join_tournament(user, tournament)

    {:ok, tournament} =
      Tournaments.update_tournament(tournament, %{starts_at: DateTime.utc_now(:second)})

    tournament = Tournaments.advance_lifecycle(tournament)

    {[_, _] = semis, [final]} =
      tournament.id |> Tournaments.list_matches() |> Enum.split_with(&(&1.round == 1))

    {tournament, semis, final}
  end
end
