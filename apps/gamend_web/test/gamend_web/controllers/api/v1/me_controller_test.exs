defmodule GamendWeb.Api.V1.MeControllerTest do
  use GamendWeb.ConnCase

  alias GamendWeb.Auth.Guardian

  describe "GET /api/v1/me" do
    test "returns user info when authenticated", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()

      {:ok, token, _claims} = Guardian.encode_and_sign(user)

      conn = conn |> put_req_header("authorization", "Bearer " <> token) |> get("/api/v1/me")

      body = json_response(conn, 200)["data"]
      assert body["id"] == user.id
      assert body["email"] == user.email
      assert Map.has_key?(body, "display_name")
      refute Map.has_key?(body, "is_admin")
      assert Map.has_key?(body, "metadata")
      assert Map.has_key?(body, "lobby_id")
      assert body["lobby_id"] == ""
      assert body["last_seen_at"] == "1970-01-01T00:00:00Z"

      # Verify linked_providers and has_password fields
      assert Map.has_key?(body, "linked_providers")
      assert body["linked_providers"]["google"] == false
      assert body["linked_providers"]["facebook"] == false
      assert body["linked_providers"]["github"] == false
      assert body["linked_providers"]["discord"] == false
      assert body["linked_providers"]["apple"] == false
      assert body["linked_providers"]["steam"] == false
      assert body["linked_providers"]["device"] == false
      # user_fixture creates user via magic link, so no password
      assert body["has_password"] == false
    end
  end

  describe "PATCH /api/v1/me/display_name" do
    test "updates the authenticated user's display_name", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/display_name", %{display_name: "API Name"})

      assert json_response(conn, 200)["data"]["display_name"] == "API Name"

      reloaded = Gamend.Repo.get(Gamend.Accounts.User, user.id)
      assert reloaded.display_name == "API Name"
    end

    test "empty display_name does not return bad request", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/display_name", %{display_name: ""})

      assert conn.status == 200
      _body = json_response(conn, 200)
    end
  end

  describe "PATCH /api/v1/me/username" do
    test "sets the handle, lowercased, and echoes it back", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/username", %{username: "New.Handle"})

      assert %{"id" => id, "username" => "new.handle"} = json_response(conn, 200)["data"]
      assert id == user.id
    end

    # Taken is a conflict, as sign-up answers it; malformed stays 422.
    test "a username another account has is 409, a malformed one 422", %{conn: conn} do
      taken = Gamend.AccountsFixtures.user_fixture()
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)
      conn = put_req_header(conn, "authorization", "Bearer " <> token)

      assert %{"error" => "validation_failed", "errors" => %{"username" => [_ | _]}} =
               conn
               |> patch("/api/v1/me/username", %{username: taken.username})
               |> json_response(409)

      assert %{"error" => "validation_failed"} =
               conn |> patch("/api/v1/me/username", %{username: "a"}) |> json_response(422)
    end
  end

  describe "a before_user_update hook that refuses" do
    defmodule RefusingUserHook do
      def before_user_update(_user, %{"username" => "reserved"}), do: {:error, :reserved_name}
      def before_user_update(_user, %{"username" => "odd.one"}), do: {:error, {:odd, 1}}
      def before_user_update(_user, %{"display_name" => "Banned"}), do: {:error, "Not that name"}
      def before_user_update(_user, attrs), do: {:ok, attrs}
    end

    setup %{conn: conn} do
      original = Application.get_env(:gamend_core, :hooks_module)
      Application.put_env(:gamend_core, :hooks_module, RefusingUserHook)

      on_exit(fn ->
        if original,
          do: Application.put_env(:gamend_core, :hooks_module, original),
          else: Application.delete_env(:gamend_core, :hooks_module)
      end)

      {:ok, token, _} = Guardian.encode_and_sign(Gamend.AccountsFixtures.user_fixture())
      %{conn: put_req_header(conn, "authorization", "Bearer " <> token)}
    end

    test "a username refused with a code is that username's error", %{conn: conn} do
      conn = patch(conn, "/api/v1/me/username", %{username: "reserved"})

      assert %{"error" => "validation_failed", "errors" => %{"username" => ["reserved_name"]}} =
               json_response(conn, 422)
    end

    # Was 422 `invalid_username`: the name was fine, the game said no.
    test "a username refused another way is 403 rejected", %{conn: conn} do
      conn = patch(conn, "/api/v1/me/username", %{username: "odd.one"})

      assert json_response(conn, 403) == %{"error" => "rejected", "message" => "{:odd, 1}"}
    end

    # Was a 500: the veto was handed to `unprocessable/2` as if a changeset.
    test "a refused display name is 403 rejected", %{conn: conn} do
      conn = patch(conn, "/api/v1/me/display_name", %{display_name: "Banned"})

      assert json_response(conn, 403) == %{"error" => "rejected", "message" => "Not that name"}
    end
  end

  describe "PATCH /api/v1/me/password" do
    test "updates password for authenticated user", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      new_password = Gamend.AccountsFixtures.valid_user_password()

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/password", %{password: new_password})

      assert json_response(conn, 200)

      # reloaded and verify password works
      reloaded = Gamend.Repo.get(Gamend.Accounts.User, user.id)
      assert Gamend.Accounts.get_user_by_email_and_password(reloaded.email, new_password)
    end

    test "empty password returns bad request", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> patch("/api/v1/me/password", %{password: ""})

      assert conn.status == 422
      body = json_response(conn, 422)
      assert Map.has_key?(body, "errors")
      assert Map.has_key?(body["errors"], "password")
    end
  end

  describe "password auth should not work for oauth-only account without password" do
    test "get_user_by_email_and_password returns nil for empty password", %{conn: _conn} do
      user = Gamend.AccountsFixtures.user_fixture(%{discord_id: "d123"})

      # user has no password, attempt to login with empty string should fail
      refute Gamend.Accounts.get_user_by_email_and_password(user.email, "")
      # and with any random string should also fail
      refute Gamend.Accounts.get_user_by_email_and_password(user.email, "pw")
    end
  end

  describe "DELETE /api/v1/me" do
    test "deletes the authenticated user's account", %{conn: conn} do
      user = Gamend.AccountsFixtures.user_fixture()
      {:ok, token, _} = Guardian.encode_and_sign(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer " <> token)
        |> delete("/api/v1/me")

      assert conn.status == 200

      # Ensure user was deleted
      assert Gamend.Repo.get(Gamend.Accounts.User, user.id) == nil
    end

    test "counts the reason the player gave, none without one, and refuses one off the list",
         %{conn: conn} do
      delete_with = fn body ->
        user = Gamend.AccountsFixtures.user_fixture()
        {:ok, token, _} = Guardian.encode_and_sign(user)

        sent =
          conn
          |> put_req_header("authorization", "Bearer " <> token)
          |> delete("/api/v1/me", body)

        {sent, user}
      end

      {listed, _} = delete_with.(%{reason: "privacy"})
      assert json_response(listed, 200)
      {unsaid, _} = delete_with.(%{})
      assert json_response(unsaid, 200)
      {off_list, kept} = delete_with.(%{reason: "spite"})
      assert json_response(off_list, 422)["error"] == "validation_failed"
      assert Gamend.Repo.get(Gamend.Accounts.User, kept.id)

      # Counted, never kept: the requests, and the one reason given.
      Gamend.Analytics.flush()

      total = fn key ->
        key
        |> Gamend.Analytics.counts(1)
        |> Map.values()
        |> Enum.flat_map(&Map.values/1)
        |> Enum.sum()
      end

      assert total.("accounts.deletion_requested") == 2
      assert total.("accounts.deletion_requested.reason:*") == 1
      assert total.("accounts.deletion_requested.reason:privacy") == 1
    end

    test "an account with a password is deleted only with it in the body", %{conn: conn} do
      _admin = Gamend.AccountsFixtures.user_fixture()

      user =
        Gamend.AccountsFixtures.user_fixture(%{email: "leaving@example.com"})
        |> Gamend.AccountsFixtures.set_password()

      {:ok, token, _} = Guardian.encode_and_sign(user)
      authed = put_req_header(conn, "authorization", "Bearer " <> token)

      refused = delete(authed, "/api/v1/me")
      assert json_response(refused, 401)["error"] == "invalid_current_password"

      wrong = delete(authed, "/api/v1/me", %{current_password: "not it at all"})
      assert json_response(wrong, 401)["error"] == "invalid_current_password"

      deleted = delete(authed, "/api/v1/me", %{current_password: "hello world!"})
      assert deleted.status == 200
      assert Gamend.Repo.get(Gamend.Accounts.User, user.id) == nil
    end
  end
end
