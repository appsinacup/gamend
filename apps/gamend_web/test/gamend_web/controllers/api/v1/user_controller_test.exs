defmodule GamendWeb.Api.V1.UserControllerTest do
  use GamendWeb.ConnCase

  alias Gamend.Accounts
  alias GamendWeb.Auth.Guardian

  import Gamend.AccountsFixtures

  test "GET /api/v1/users returns search results", %{conn: conn} do
    a = user_fixture(%{email: "search-me@example.com"})
    {:ok, a} = Accounts.update_user_display_name(a, %{"display_name" => "SearchMe"})

    resp = conn |> get("/api/v1/users", %{q: "Search"}) |> json_response(200)
    assert Enum.any?(resp["data"], fn r -> r["id"] == a.id end)
    assert Enum.all?(resp["data"], fn r -> not Map.has_key?(r, "email") end)
  end

  test "GET /api/v1/users does not search by email", %{conn: conn} do
    user = user_fixture(%{email: "hidden-search@example.com"})
    {:ok, _user} = Accounts.update_user_display_name(user, %{"display_name" => "VisibleName"})

    conn = get(conn, "/api/v1/users", %{q: "hidden-search"})
    resp = json_response(conn, 200)

    assert resp["data"] == []
    assert resp["meta"]["total_count"] == 0
  end

  test "search pagination returns total_count and total_pages", %{conn: conn} do
    # create 3 matching users
    for email <- ["many1@example.com", "many2@example.com", "other@example.com"] do
      user = user_fixture(%{email: email})
      {:ok, _user} = Accounts.update_user_display_name(user, %{"display_name" => "Many"})
    end

    resp1 =
      conn |> get("/api/v1/users", %{q: "Many", page: 1, page_size: 2}) |> json_response(200)

    assert length(resp1["data"]) == 2
    assert %{"total_count" => 3, "total_pages" => 2, "has_more" => true} = resp1["meta"]

    resp2 =
      conn |> get("/api/v1/users", %{q: "Many", page: 2, page_size: 2}) |> json_response(200)

    assert length(resp2["data"]) == 1
    assert %{"total_count" => 3, "has_more" => false} = resp2["meta"]
  end

  test "GET /api/v1/users/:id returns user info", %{conn: conn} do
    u = user_fixture(%{email: "foo-user@example.com"})
    {:ok, u} = Accounts.update_user_display_name(u, %{"display_name" => "FooUser"})

    conn = get(conn, "/api/v1/users/#{u.id}")
    assert conn.status == 200
    resp = json_response(conn, 200)["data"]
    assert resp["id"] == u.id
    refute Map.has_key?(resp, "email")
    # Another user's lobby and party are private: not even an empty field.
    refute Map.has_key?(resp, "lobby_id")
    refute Map.has_key?(resp, "party_id")
    assert resp["last_seen_at"] == "1970-01-01T00:00:00Z"
  end

  test "GET /api/v1/users/:id says nothing of when the player is online", %{conn: conn} do
    u = user_fixture(%{email: "seen-user@example.com"})

    u
    |> Ecto.Changeset.change(is_online: true, last_seen_at: DateTime.utc_now(:second))
    |> Gamend.Repo.update!()

    Gamend.Accounts.invalidate_user_cache_by_id(u.id)

    resp = conn |> get("/api/v1/users/#{u.id}") |> json_response(200) |> Map.fetch!("data")

    assert resp["is_online"] == false
    assert resp["last_seen_at"] == "1970-01-01T00:00:00Z"
  end

  test "GET /api/v1/users/:id returns 404 if not found", %{conn: conn} do
    conn = get(conn, "/api/v1/users/00000000-0000-0000-0000-000000000000")
    assert conn.status == 404
  end

  describe "public metadata exposure" do
    # Both endpoints are unauthenticated, so whatever they return about a user
    # is world-readable and reachable by guessing a name prefix. They used to
    # return `user.metadata` whole, which for a game that keeps position or
    # routing in there is a stranger tracking a named player.

    setup do
      previous = Application.get_env(:gamend_web, GamendWeb.Features)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:gamend_web, GamendWeb.Features, previous),
          else: Application.delete_env(:gamend_web, GamendWeb.Features)
      end)

      user = user_fixture(%{email: "meta-leak@example.com"})
      {:ok, user} = Accounts.update_user_display_name(user, %{"display_name" => "MetaLeak"})

      {:ok, user} =
        Accounts.merge_metadata(user, %{
          "learning" => %{"course_id" => "languages", "lesson_id" => "es_es"},
          "map_route" => "es:madrid,sevilla",
          "map_city_id" => "madrid"
        })

      %{user: user}
    end

    defp allow_keys(keys) do
      config = Application.get_env(:gamend_web, GamendWeb.Features, [])

      Application.put_env(
        :gamend_web,
        GamendWeb.Features,
        Keyword.put(config, :public_user_metadata_keys, keys)
      )
    end

    test "search strips metadata by default", %{conn: conn, user: user} do
      allow_keys([])

      row =
        conn
        |> get("/api/v1/users", %{q: "MetaLeak"})
        |> json_response(200)
        |> Map.fetch!("data")
        |> Enum.find(&(&1["id"] == user.id))

      assert row["display_name"] == "MetaLeak"
      assert row["metadata"] == %{}
    end

    test "show strips metadata by default", %{conn: conn, user: user} do
      allow_keys([])

      resp =
        conn |> get("/api/v1/users/#{user.id}") |> json_response(200) |> Map.fetch!("data")

      assert resp["metadata"] == %{}
    end

    test "an allow-listed key is returned and everything else still is not", %{
      conn: conn,
      user: user
    } do
      allow_keys(["learning"])

      resp =
        conn |> get("/api/v1/users/#{user.id}") |> json_response(200) |> Map.fetch!("data")

      assert resp["metadata"]["learning"]["lesson_id"] == "es_es"
      refute Map.has_key?(resp["metadata"], "map_route")
      refute Map.has_key?(resp["metadata"], "map_city_id")
    end

    test "the avatar takes a signed-in caller", %{conn: conn, user: user} do
      # profile_url is often a photograph of the account holder, copied from the
      # provider they signed in with: an open name search must not return it.
      reader = user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(reader)
      authed = put_req_header(conn, "authorization", "Bearer " <> token)
      avatar = Accounts.User.public_avatar_url(user)

      for {conn, shown} <- [{conn, ""}, {authed, avatar}] do
        row =
          conn
          |> get("/api/v1/users", %{q: "MetaLeak"})
          |> json_response(200)
          |> Map.fetch!("data")
          |> Enum.find(&(&1["id"] == user.id))

        assert row["profile_url"] == shown

        resp = conn |> get("/api/v1/users/#{user.id}") |> json_response(200)
        assert resp["data"]["profile_url"] == shown
      end
    end

    test "friendship says what the user is to the caller", %{conn: conn, user: user} do
      reader = user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(reader)
      authed = put_req_header(conn, "authorization", "Bearer " <> token)

      friendship = fn conn ->
        conn
        |> get("/api/v1/users/#{user.id}")
        |> json_response(200)
        |> get_in(["data", "friendship"])
      end

      assert friendship.(conn) == "none"
      assert friendship.(authed) == "none"

      {:ok, _} = Gamend.Friends.create_request(reader.id, user.id)
      assert friendship.(authed) == "sent"
      # Theirs alone: a visitor and the other player read nothing of it.
      assert friendship.(conn) == "none"

      {:ok, _} = Gamend.Friends.block_user(reader, user.id)
      assert friendship.(authed) == "blocked"

      found =
        authed
        |> get("/api/v1/users", %{q: "MetaLeak"})
        |> json_response(200)
        |> Map.fetch!("data")
        |> Enum.find(&(&1["id"] == user.id))

      assert found["friendship"] == "blocked"
    end

    test "presence is blank for a signed-in stranger too", %{conn: conn, user: user} do
      {:ok, _} = Accounts.set_user_online(user.id)
      {:ok, token, _} = Guardian.encode_and_sign(user_fixture())

      resp =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> get("/api/v1/users/#{user.id}")
        |> json_response(200)
        |> Map.fetch!("data")

      assert resp["is_online"] == false
      assert resp["last_seen_at"] == "1970-01-01T00:00:00Z"
    end
  end

  describe "GET /api/v1/users/by_username/:username" do
    test "answers that one player, in any letter case", %{conn: conn} do
      user = user_fixture(%{username: "handle#{System.unique_integer([:positive])}"})
      _longer = user_fixture(%{username: user.username <> "2"})

      for username <- [user.username, String.upcase(user.username)] do
        resp = conn |> get("/api/v1/users/by_username/#{username}") |> json_response(200)
        assert resp["data"]["id"] == user.id
      end

      # The answer is `GET /users/:id`'s, with what it leaves out.
      by_username =
        conn |> get("/api/v1/users/by_username/#{user.username}") |> json_response(200)

      assert by_username == conn |> get("/api/v1/users/#{user.id}") |> json_response(200)
      refute Map.has_key?(by_username["data"], "email")
    end

    test "a prefix, an id or an email is not a username", %{conn: conn} do
      user = user_fixture(%{username: "handle#{System.unique_integer([:positive])}"})

      for other <- [String.slice(user.username, 0..-2//1), user.id, user.email] do
        resp = conn |> get("/api/v1/users/by_username/#{other}") |> json_response(404)
        assert resp["error"] == "not_found"
      end
    end
  end
end
