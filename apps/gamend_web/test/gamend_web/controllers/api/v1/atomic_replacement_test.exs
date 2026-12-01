defmodule GamendWeb.Api.V1.AtomicReplacementTest do
  use GamendWeb.ConnCase, async: false

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Lobbies
  alias Gamend.Matchmaking
  alias Gamend.Parties
  alias Gamend.ReadyChecks
  alias GamendWeb.Auth.Guardian

  defmodule RefuseReadyCheck do
    use Gamend.TestSupport.NoopHooks

    @impl true
    def before_ready_check_open(_subject, _members), do: {:error, :not_now}
  end

  test "a refused reset leaves the pending check available for targeted replacement" do
    host = AccountsFixtures.user_fixture()
    member = AccountsFixtures.user_fixture()
    {:ok, lobby} = Lobbies.create_lobby(%{host_id: host.id})
    {:ok, _} = Lobbies.join_lobby(member, lobby)

    open_path = "/api/v1/lobbies/ready_check"
    initial = post(as(host), open_path, %{})
    id = json_response(initial, 201)["data"]["id"]
    path = "/api/v1/lobbies/#{lobby.id}/ready_check/#{id}/replace"

    previous = Application.get_env(:gamend_core, :hooks_module)
    on_exit(fn -> Application.put_env(:gamend_core, :hooks_module, previous) end)
    Application.put_env(:gamend_core, :hooks_module, RefuseReadyCheck)

    assert json_response(post(as(host), open_path, %{}), 403)["error"] == "rejected"
    assert json_response(post(as(host), path, %{}), 403)["error"] == "rejected"
    assert %{id: ^id, status: "pending"} = ReadyChecks.pending_for_lobby(lobby.id)

    Application.put_env(:gamend_core, :hooks_module, previous)
    assert json_response(post(as(member), path, %{}), 403)["error"] == "not_host"

    replacement = post(as(host), path, %{})
    new_id = json_response(replacement, 201)["data"]["id"]
    assert new_id != id
    assert json_response(post(as(host), path, %{}), 404)
    assert %{id: ^new_id} = ReadyChecks.pending_for_lobby(lobby.id)
  end

  test "a ready check conflict rolls back the cancellation in the transaction" do
    host = AccountsFixtures.user_fixture()
    busy = AccountsFixtures.user_fixture()
    {:ok, lobby} = Lobbies.create_lobby(%{host_id: host.id})
    {:ok, old} = ReadyChecks.open(lobby, [host.id])
    {:ok, _} = ReadyChecks.open(:matchmaking, [busy.id], timeout_ms: 60_000)

    assert {:error, :already_pending} = ReadyChecks.reset(lobby, [host.id, busy.id])
    assert ReadyChecks.pending_for_lobby(lobby.id).id == old.id
  end

  test "party leader replaces its named ready check" do
    leader = AccountsFixtures.user_fixture()
    {:ok, party} = Parties.create_party(leader)
    first = post(as(leader), "/api/v1/parties/ready_check", %{})
    id = json_response(first, 201)["data"]["id"]
    path = "/api/v1/parties/#{party.id}/ready_check/#{id}/replace"

    second = post(as(leader), path, %{})
    assert json_response(second, 201)["data"]["id"] != id
    assert json_response(post(as(leader), path, %{}), 404)
  end

  test "party replacement keeps the old party on failure and reseats only the leader on success" do
    leader = AccountsFixtures.user_fixture()
    member = AccountsFixtures.user_fixture()
    {:ok, party} = Parties.create_party(leader)
    {:ok, _member} = member |> Ecto.Changeset.change(party_id: party.id) |> Gamend.Repo.update()
    path = "/api/v1/parties/#{party.id}/replace"

    assert json_response(post(as(member), path, %{}), 403)["error"] == "not_leader"
    assert json_response(post(as(leader), path, %{max_size: 1}), 422)
    assert Accounts.get_user(leader.id).party_id == party.id
    assert Accounts.get_user(member.id).party_id == party.id

    response = post(as(leader), path, %{max_size: 3})
    assert %{"id" => id, "max_size" => 3, "members" => [_]} = json_response(response, 201)["data"]
    assert id != party.id
    assert Accounts.get_user(leader.id).party_id == id
    assert Accounts.get_user(member.id).party_id == nil
    assert json_response(post(as(leader), path, %{}), 404)
  end

  test "ticket replacement preserves the previous search on failure and refuses stale retries" do
    user = AccountsFixtures.user_fixture()
    {:ok, old} = Matchmaking.join(user, %{"mode" => "original"})
    path = "/api/v1/matchmaking/tickets/#{old.id}/replace"

    assert json_response(post(as(user), path, %{min_players: 5, max_players: 2}), 422)
    assert %{id: id, queued_at: queued_at} = Matchmaking.current_ticket(user.id)
    assert id == old.id
    assert queued_at == old.queued_at

    response = post(as(user), path, %{match_params: %{"mode" => "new"}})

    assert %{"id" => replacement, "match_params" => %{"mode" => "new"}} =
             json_response(response, 201)["data"]

    assert replacement != id
    assert json_response(post(as(user), path, %{}), 409)["error"] == "state_changed"
    assert %{id: ^replacement} = Matchmaking.current_ticket(user.id)
  end

  test "ticket replacement changes the search for the entire party" do
    leader = AccountsFixtures.user_fixture()
    member = AccountsFixtures.user_fixture()
    {:ok, party} = Parties.create_party(leader)
    {:ok, member} = member |> Ecto.Changeset.change(party_id: party.id) |> Gamend.Repo.update()
    {:ok, old} = Matchmaking.join(Gamend.Repo.reload!(leader), %{"mode" => "original"})
    old_member = Matchmaking.current_ticket(member.id)

    path = "/api/v1/matchmaking/tickets/#{old.id}/replace"
    response = post(as(leader), path, %{match_params: %{"mode" => "new"}})
    assert %{"id" => id} = json_response(response, 201)["data"]
    assert %{id: ^id, party_id: party_id} = Matchmaking.current_ticket(leader.id)
    assert party_id == party.id

    assert %{id: member_id, match_params: %{"mode" => "new"}} =
             Matchmaking.current_ticket(member.id)

    assert member_id != old_member.id
  end

  test "a ticket already claimed for a match cannot be replaced" do
    user = AccountsFixtures.user_fixture()
    {:ok, old} = Matchmaking.join(user, %{})
    {:ok, [_]} = Matchmaking.claim([old])

    response = post(as(user), "/api/v1/matchmaking/tickets/#{old.id}/replace", %{})
    assert json_response(response, 409)["error"] == "state_changed"
  end

  test "a move keeps the source on refusal and rejects stale source IDs" do
    host = AccountsFixtures.user_fixture()
    target_host = AccountsFixtures.user_fixture()
    {:ok, source} = Lobbies.create_lobby(%{host_id: host.id})
    {:ok, target} = Lobbies.create_lobby(%{host_id: target_host.id, password: "move-secret"})
    path = "/api/v1/lobbies/#{target.id}/move"

    assert json_response(post(as(host), path, %{from_lobby_id: source.id}), 403)["error"] ==
             "password_required"

    same_room =
      post(as(host), "/api/v1/lobbies/#{source.id}/move", %{
        from_lobby_id: String.upcase(source.id)
      })

    assert json_response(same_room, 409)["error"] == "already_in_lobby"
    assert Accounts.get_user(host.id).lobby_id == source.id
    assert Lobbies.get_lobby(source.id)

    params = %{from_lobby_id: source.id, password: "move-secret"}
    assert json_response(post(as(host), path, params), 200)["data"]["id"] == target.id
    assert Accounts.get_user(host.id).lobby_id == target.id
    assert Lobbies.get_lobby(source.id) == nil
    assert json_response(post(as(host), path, params), 404)
  end

  defp as(user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    build_conn() |> put_req_header("authorization", "Bearer " <> token)
  end
end
