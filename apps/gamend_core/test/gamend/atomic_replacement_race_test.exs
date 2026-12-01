defmodule Gamend.AtomicReplacementRaceTest do
  use Gamend.RaceCase

  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Lobbies
  alias Gamend.Lobbies.Lobby
  alias Gamend.Matchmaking
  alias Gamend.Matchmaking.Ticket
  alias Gamend.ReadyChecks

  test "only one replacement can retire the same ready check" do
    {host, lobby, old} =
      unboxed(fn ->
        host = AccountsFixtures.unconfirmed_user_fixture()
        {:ok, lobby} = Lobbies.create_lobby(%{host_id: host.id})
        {:ok, old} = ReadyChecks.open(lobby, :members)
        {host, lobby, old}
      end)

    cleanup(fn ->
      Repo.delete_all(from l in Lobby, where: l.id == ^lobby.id)
      Repo.delete_all(from u in User, where: u.id == ^host.id)
    end)

    results = race(2, fn _ -> ReadyChecks.replace(lobby, old.id, :members, []) end)

    assert [{:ok, replacement}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert {:error, :not_found} in results
    assert unboxed(fn -> ReadyChecks.pending_for_lobby(lobby.id).id end) == replacement.id
  end

  test "matching and replacement cannot both claim an old ticket" do
    {user, old} =
      unboxed(fn ->
        user = AccountsFixtures.unconfirmed_user_fixture()
        {:ok, old} = Matchmaking.join(user, %{"mode" => "original"})
        {user, old}
      end)

    cleanup(fn ->
      Repo.delete_all(from t in Ticket, where: t.user_id == ^user.id)
      Repo.delete_all(from u in User, where: u.id == ^user.id)
    end)

    results =
      race([
        fn -> Matchmaking.claim([old]) end,
        fn -> Matchmaking.replace_ticket(user, old.id, %{"mode" => "new"}, nil, nil) end
      ])

    case results do
      [{:ok, [claimed]}, {:error, :state_changed}] ->
        assert claimed.id == old.id
        assert unboxed(fn -> Matchmaking.current_ticket(user.id) end) == nil

      [:conflict, {:ok, replacement}] ->
        assert unboxed(fn -> Matchmaking.current_ticket(user.id).id end) == replacement.id

      unexpected ->
        flunk("unexpected outcomes: #{inspect(unexpected)}")
    end
  end
end
