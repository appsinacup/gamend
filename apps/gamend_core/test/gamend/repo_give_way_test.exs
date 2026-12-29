defmodule Gamend.RepoGiveWayTest do
  @moduledoc """
  `Gamend.Repo.give_way/1`: the side that lets go of a lock and tries again,
  and the advisory lock that says when it was lost.
  """

  use Gamend.RaceCase

  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.AfterCommit
  alias Gamend.Lock
  alias Gamend.Repo.AdvisoryLock

  if Application.compile_env(:gamend_core, [Gamend.Repo, :adapter]) != Ecto.Adapters.Postgres do
    @moduletag skip: "SQLite has no row locks"
  end

  setup do
    user = unboxed(fn -> AccountsFixtures.user_fixture() end)
    cleanup(fn -> Repo.delete_all(from u in User, where: u.id == ^user.id) end)
    %{row: from(u in User, where: u.id == ^user.id)}
  end

  # Holds `take` for longer than one try waits, while `fun` runs.
  defp while_held(take, fun) do
    held = :atomics.new(1, [])

    [_, result] =
      race([
        fn ->
          Repo.transaction(fn ->
            take.()
            :atomics.put(held, 1, 1)
            Process.sleep(600)
          end)
        end,
        fn ->
          wait_for(held)
          fun.()
        end
      ])

    result
  end

  defp wait_for(held) do
    if :atomics.get(held, 1) == 0 do
      Process.sleep(5)
      wait_for(held)
    end
  end

  test "tries again until the row is free, and only the last try's effects run", %{row: row} do
    test = self()

    result =
      while_held(fn -> Repo.one!(Repo.lock_rows(row, :update)) end, fn ->
        Repo.give_way(fn ->
          send(test, :tried)
          AfterCommit.defer(fn -> send(test, :committed) end)
          Repo.update_all(row, set: [display_name: "given"])
        end)
      end)

    assert {:ok, {1, _}} = result
    assert_received :tried
    assert_received :tried
    assert_received :committed
    refute_received :committed
  end

  test "so does a lock that gives way, whose first tries queue nothing", %{row: row} do
    test = self()

    result =
      while_held(fn -> Repo.one!(Repo.lock_rows(row, :update)) end, fn ->
        Lock.serialize("give_way_test", "one", [give_way: true], fn ->
          AfterCommit.defer(fn -> send(test, :committed) end)
          Repo.update_all(row, set: [display_name: "given"])
        end)
      end)

    assert {:ok, {1, _}} = result
    assert_received :committed
    refute_received :committed
  end

  test "a section whose advisory lock was not won does not run" do
    test = self()

    result =
      while_held(fn -> AdvisoryLock.lock("give_way_test", "two") end, fn ->
        Repo.transaction(fn ->
          Repo.query!("SET LOCAL lock_timeout = '50ms'")
          AdvisoryLock.lock("give_way_test", "two")
          send(test, :ran_unlocked)
        end)
      end)

    assert {:raised, error} = result
    assert Repo.lock_conflict?(error)
    refute_received :ran_unlocked
  end
end
