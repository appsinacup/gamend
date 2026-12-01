defmodule Gamend.LobbyReplaceRaceTest do
  use Gamend.RaceCase

  alias Gamend.Accounts.User
  alias Gamend.AccountsFixtures
  alias Gamend.Lobbies
  alias Gamend.Lobbies.Lobby

  test "two replacements of the same lobby leave exactly one fresh lobby" do
    {host, old} =
      unboxed(fn ->
        host = AccountsFixtures.unconfirmed_user_fixture()
        {:ok, lobby} = Lobbies.create_lobby(%{host_id: host.id})
        {host, lobby}
      end)

    cleanup(fn ->
      Repo.delete_all(from l in Lobby, where: l.host_id == ^host.id)
      Repo.delete_all(from u in User, where: u.id == ^host.id)
    end)

    results =
      race([
        fn -> Lobbies.replace_lobby(old, %{title: "First"}) end,
        fn -> Lobbies.replace_lobby(old, %{title: "Second"}) end
      ])

    assert [{:ok, replacement}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert {:error, :not_found} in results

    unboxed(fn ->
      assert Repo.reload!(host).lobby_id == replacement.id

      assert Repo.all(from l in Lobby, where: l.host_id == ^host.id, select: l.id) == [
               replacement.id
             ]
    end)
  end
end
