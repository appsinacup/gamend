defmodule GamendWeb.ResultEventsTest do
  # A play's writes (`Gamend.Results`) as the user and lobby channels push them.
  use ExUnit.Case
  import Phoenix.ChannelTest

  alias Gamend.AccountsFixtures
  alias Gamend.Lobbies
  alias Gamend.Results
  alias GamendWeb.Auth.Guardian

  setup tags do
    Gamend.DataCase.setup_sandbox(tags)
    :ok
  end

  @endpoint GamendWeb.Endpoint

  defp connect_as(user) do
    {:ok, token, _claims} = Guardian.encode_and_sign(user)
    {:ok, socket} = connect(GamendWeb.UserSocket, %{"token" => token})
    socket
  end

  test "settings added to a play reach its owner" do
    user = AccountsFixtures.user_fixture()
    {:ok, _, _socket} = user |> connect_as() |> subscribe_and_join("user:#{user.id}", %{})

    {:ok, result} = Results.start(user.id, "match")
    {:ok, _} = Results.update_metadata(result, %{"seed" => 7})

    id = result.id
    assert_push "result_started", %{"id" => ^id, "metadata" => started}
    assert started == %{}
    assert_push "result_updated", %{"id" => ^id, "status" => "open", "metadata" => %{"seed" => 7}}
  end

  test "and the members of its lobby, when they may read it" do
    host = AccountsFixtures.user_fixture()
    {:ok, lobby} = Lobbies.create_lobby(%{title: "results-room", host_id: host.id})
    {:ok, _, _socket} = host |> connect_as() |> subscribe_and_join("lobby:#{lobby.id}", %{})

    {:ok, own} = Results.start(host.id, "match", lobby_id: lobby.id)
    {:ok, _} = Results.update_metadata(own, %{"seed" => 1})
    refute_push "result_updated", _, 50

    {:ok, shared} =
      Results.start(host.id, "match", lobby_id: lobby.id, visibility: :lobby_members_only)

    {:ok, _} = Results.update_metadata(shared, %{"seed" => 2})

    id = shared.id
    assert_push "result_updated", %{"id" => ^id, "metadata" => %{"seed" => 2}}
  end
end
