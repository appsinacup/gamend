defmodule GamendWeb.LobbiesChannelTest do
  use ExUnit.Case
  import Phoenix.ChannelTest

  alias Gamend.AccountsFixtures
  alias Gamend.Lobbies
  alias GamendWeb.Auth.Guardian
  alias GamendWeb.UserSocket

  setup tags do
    Gamend.DataCase.setup_sandbox(tags)
    :ok
  end

  @endpoint GamendWeb.Endpoint

  test "clients can join lobbies topic and receive lobby_created, updated, membership changes, and deleted" do
    host = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    member = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()

    # Authenticated socket to subscribe to global lobbies
    observer = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    {:ok, token, _} = Guardian.encode_and_sign(observer)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    {:ok, _, _socket} = subscribe_and_join(socket, "lobbies", %{})

    # create lobby (this should broadcast a lobby_created event)
    {:ok, lobby} = Lobbies.create_lobby(%{title: "global-room", host_id: host.id})

    assert_push "lobby_created", %{id: id}
    assert id == lobby.id

    # membership change (joining as member should broadcast lobby_membership_changed)
    assert {:ok, _} = Lobbies.join_lobby(member, lobby)
    assert_push "lobby_membership_changed", %{id: id2}
    assert id2 == lobby.id

    # update lobby by host
    {:ok, _updated} = Lobbies.update_lobby_by_host(host, lobby, %{"title" => "Brand New"})
    assert_push "lobby_updated", %{title: "Brand New"}

    # delete lobby (broadcasts a lobby_deleted event)
    {:ok, deleted} = Lobbies.delete_lobby(lobby)
    assert_push "lobby_deleted", %{id: id3}
    assert id3 == deleted.id
  end

  test "hidden lobbies never reach the lobbies topic; visibility changes are a delete or a create" do
    host = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    member = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    other = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    observer = AccountsFixtures.user_fixture() |> AccountsFixtures.set_password()
    {:ok, token, _} = Guardian.encode_and_sign(observer)
    {:ok, socket} = connect(UserSocket, %{"token" => token})
    {:ok, _, _socket} = subscribe_and_join(socket, "lobbies", %{})

    # Hidden throughout: no create, update, membership change or delete.
    {:ok, hidden} =
      Lobbies.create_lobby(%{title: "secret-room", host_id: host.id, is_hidden: true})

    {:ok, hidden} = Lobbies.update_lobby_by_host(host, hidden, %{"title" => "Still Secret"})
    assert {:ok, _} = Lobbies.join_lobby(member, hidden, %{bypass_hidden: true})
    {:ok, _} = Lobbies.delete_lobby(hidden)

    refute_push "lobby_created", %{}
    refute_push "lobby_updated", %{}
    refute_push "lobby_membership_changed", %{}
    refute_push "lobby_deleted", %{}

    # Visible, then hidden: a delete. Hidden again, then visible: a create.
    {:ok, shown} = Lobbies.create_lobby(%{title: "open-room", host_id: other.id})
    shown_id = shown.id
    assert_push "lobby_created", %{id: ^shown_id}

    {:ok, shown} = Lobbies.update_lobby_by_host(other, shown, %{"is_hidden" => true})
    assert_push "lobby_deleted", %{id: ^shown_id}
    refute_push "lobby_updated", %{}

    {:ok, _} = Lobbies.update_lobby_by_host(other, shown, %{"is_hidden" => false})
    assert_push "lobby_created", %{id: ^shown_id, is_hidden: false}
  end
end
