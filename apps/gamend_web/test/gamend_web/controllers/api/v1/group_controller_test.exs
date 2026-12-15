defmodule GamendWeb.Api.V1.GroupControllerTest.HooksDenyGroupJoin do
  def before_group_join(_user, _group, _opts), do: {:error, :level_too_low}
end

defmodule GamendWeb.Api.V1.GroupControllerTest.HooksRefuseGroupChanges do
  def before_group_create(_user, _attrs), do: {:error, "No new guilds this season"}
  def before_group_update(_group, _attrs), do: {:error, :update_blocked}
  def before_group_delete(_group), do: {:error, "The hall is closed"}
  def before_group_kick(_admin_id, _target_id, _group_id), do: {:error, :kick_blocked}
end

defmodule GamendWeb.Api.V1.GroupControllerTest do
  use GamendWeb.ConnCase

  alias Gamend.AccountsFixtures
  alias Gamend.Groups
  alias Gamend.Repo
  alias GamendWeb.Auth.Guardian

  defp auth_conn(conn, user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    put_req_header(conn, "authorization", "Bearer " <> token)
  end

  defp create_user, do: AccountsFixtures.user_fixture()

  # Every `before_group_*` hook a test reaches after this refuses.
  defp refuse_group_changes do
    original = Application.get_env(:gamend_core, :hooks_module)

    on_exit(fn ->
      if original,
        do: Application.put_env(:gamend_core, :hooks_module, original),
        else: Application.delete_env(:gamend_core, :hooks_module)
    end)

    Application.put_env(
      :gamend_core,
      :hooks_module,
      GamendWeb.Api.V1.GroupControllerTest.HooksRefuseGroupChanges
    )
  end

  # ---------------------------------------------------------------------------
  # Index / Show
  # ---------------------------------------------------------------------------

  describe "GET /api/v1/groups" do
    test "lists public groups", %{conn: conn} do
      owner = create_user()
      {:ok, _} = Groups.create_group(owner.id, %{"title" => "Listed", "type" => "public"})

      conn = get(conn, "/api/v1/groups")
      assert %{"data" => data} = json_response(conn, 200)
      titles = Enum.map(data, & &1["title"])
      assert "Listed" in titles
    end

    test "excludes hidden groups", %{conn: conn} do
      owner = create_user()
      {:ok, _} = Groups.create_group(owner.id, %{"title" => "Secret", "type" => "hidden"})

      conn = get(conn, "/api/v1/groups")
      %{"data" => data} = json_response(conn, 200)
      titles = Enum.map(data, & &1["title"])
      refute "Secret" in titles
    end

    test "supports pagination params", %{conn: conn} do
      owner = create_user()

      for i <- 1..3 do
        {:ok, _} = Groups.create_group(owner.id, %{"title" => "Pg#{i}", "type" => "public"})
      end

      conn = get(conn, "/api/v1/groups?page=1&page_size=2")
      assert %{"data" => data, "meta" => meta} = json_response(conn, 200)
      assert length(data) == 2
      assert meta["page"] == 1
      assert meta["page_size"] == 2
    end

    test "supports title filter", %{conn: conn} do
      owner = create_user()
      {:ok, _} = Groups.create_group(owner.id, %{"title" => "FilterTarget", "type" => "public"})
      {:ok, _} = Groups.create_group(owner.id, %{"title" => "Other", "type" => "public"})

      conn = get(conn, "/api/v1/groups?title=FilterTarget")
      assert %{"data" => data} = json_response(conn, 200)
      assert length(data) == 1
      assert hd(data)["title"] == "FilterTarget"
    end
  end

  describe "GET /api/v1/groups/:id" do
    test "shows a group", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Shown"})

      conn = get(conn, "/api/v1/groups/#{group.id}")
      resp = json_response(conn, 200)["data"]
      assert %{"id" => _, "title" => "Shown", "slug" => "shown"} = resp
      assert Map.has_key?(resp, "creator_name")
    end

    test "shows a hidden group to its members only", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Covert", "type" => "hidden"})

      member_conn = conn |> auth_conn(owner) |> get("/api/v1/groups/#{group.id}")
      assert %{"title" => "Covert"} = json_response(member_conn, 200)["data"]

      stranger_conn = conn |> auth_conn(create_user()) |> get("/api/v1/groups/#{group.id}")
      assert json_response(stranger_conn, 404)
    end

    test "returns 404 for missing group", %{conn: conn} do
      conn = get(conn, "/api/v1/groups/00000000-0000-0000-0000-000000000000")
      assert json_response(conn, 404)
    end

    test "returns 404 for non-numeric id", %{conn: conn} do
      conn = get(conn, "/api/v1/groups/abc")
      assert json_response(conn, 404)
    end
  end

  # ---------------------------------------------------------------------------
  # Create / Update / Delete
  # ---------------------------------------------------------------------------

  describe "POST /api/v1/groups" do
    test "creates a group (authenticated)", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> post("/api/v1/groups", %{title: "Created", type: "public"})

      resp = json_response(conn, 201)["data"]
      assert %{"id" => _, "title" => "Created"} = resp
      assert Map.has_key?(resp, "creator_name")
    end

    test "a missing title answers 422 validation_failed", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> post("/api/v1/groups", %{type: "public"})

      assert %{"error" => "validation_failed", "errors" => %{"title" => [_]}} =
               json_response(conn, 422)
    end

    test "a slug the creator already has answers 409", %{conn: conn} do
      user = create_user()
      {:ok, _} = Groups.create_group(user.id, %{"title" => "Guild", "slug" => "guild"})

      conn =
        conn
        |> auth_conn(user)
        |> post("/api/v1/groups", %{title: "Other", slug: "guild"})

      assert %{"error" => "validation_failed", "errors" => %{"slug" => [_]}} =
               json_response(conn, 409)
    end
  end

  describe "PATCH /api/v1/groups/:id" do
    test "admin can update group", %{conn: conn} do
      user = create_user()
      {:ok, group} = Groups.create_group(user.id, %{"title" => "Old"})

      conn =
        conn
        |> auth_conn(user)
        # update the title
        |> patch("/api/v1/groups/#{group.id}", %{title: "New"})

      assert %{"title" => "New"} = json_response(conn, 200)["data"]
    end

    test "a slug the creator already has answers 409", %{conn: conn} do
      user = create_user()
      {:ok, _} = Groups.create_group(user.id, %{"title" => "First", "slug" => "first"})
      {:ok, group} = Groups.create_group(user.id, %{"title" => "Second", "slug" => "second"})

      conn =
        conn
        |> auth_conn(user)
        |> patch("/api/v1/groups/#{group.id}", %{slug: "first"})

      assert %{"error" => "validation_failed", "errors" => %{"slug" => [_]}} =
               json_response(conn, 409)
    end

    test "invalid input answers 422", %{conn: conn} do
      user = create_user()
      {:ok, group} = Groups.create_group(user.id, %{"title" => "Valid"})

      conn =
        conn
        |> auth_conn(user)
        |> patch("/api/v1/groups/#{group.id}", %{slowdown: -1})

      assert json_response(conn, 422)["error"] == "validation_failed"
    end

    test "non-admin cannot update", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Locked"})

      conn =
        conn
        |> auth_conn(other)
        |> patch("/api/v1/groups/#{group.id}", %{title: "Hacked"})

      assert json_response(conn, 403)
    end
  end

  # ---------------------------------------------------------------------------
  # Join / Leave
  # ---------------------------------------------------------------------------

  describe "POST /api/v1/groups/:id/join" do
    test "user can join public group", %{conn: conn} do
      owner = create_user()
      joiner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "JoinMe", "type" => "public"})

      conn =
        conn
        |> auth_conn(joiner)
        |> post("/api/v1/groups/#{group.id}/join")

      assert json_response(conn, 200)
      assert Groups.member?(group.id, joiner.id)
    end

    test "creates join request when joining private group", %{conn: conn} do
      owner = create_user()
      joiner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "PrvJoin", "type" => "private"})

      conn =
        conn
        |> auth_conn(joiner)
        |> post("/api/v1/groups/#{group.id}/join")

      assert %{"status" => "pending"} = json_response(conn, 201)["data"]
      refute Groups.member?(group.id, joiner.id)
    end

    test "returns 403 when joining hidden group", %{conn: conn} do
      owner = create_user()
      joiner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "HidJoin", "type" => "hidden"})

      conn =
        conn
        |> auth_conn(joiner)
        |> post("/api/v1/groups/#{group.id}/join")

      assert %{"error" => "not_joinable"} = json_response(conn, 403)
    end

    test "returns 200 when already a member (idempotent)", %{conn: conn} do
      owner = create_user()
      joiner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "AlrJoin", "type" => "public"})
      {:ok, _} = Groups.join_group(joiner.id, group.id)

      conn =
        conn
        |> auth_conn(joiner)
        |> post("/api/v1/groups/#{group.id}/join")

      assert json_response(conn, 200)
    end

    test "returns 403 when blocked by before_group_join hook", %{conn: conn} do
      original = Application.get_env(:gamend_core, :hooks_module)

      on_exit(fn ->
        if original do
          Application.put_env(:gamend_core, :hooks_module, original)
        else
          Application.delete_env(:gamend_core, :hooks_module)
        end
      end)

      Application.put_env(
        :gamend_core,
        :hooks_module,
        GamendWeb.Api.V1.GroupControllerTest.HooksDenyGroupJoin
      )

      owner = create_user()
      joiner = create_user()

      {:ok, group} =
        Groups.create_group(owner.id, %{"title" => "JoinBlocked", "type" => "public"})

      conn =
        conn
        |> auth_conn(joiner)
        |> post("/api/v1/groups/#{group.id}/join")

      assert %{"error" => "rejected", "message" => ":level_too_low"} = json_response(conn, 403)
      refute Groups.member?(group.id, joiner.id)
    end
  end

  describe "DELETE /api/v1/groups/:id" do
    test "an admin deletes the group with its members in it", %{conn: conn} do
      owner = create_user()
      member = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "DeleteMe", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)

      conn = conn |> auth_conn(owner) |> delete("/api/v1/groups/#{group.id}")

      assert json_response(conn, 200)
      refute Groups.get_group(group.id)
      refute Groups.member?(group.id, member.id)
    end

    test "a member who is not an admin is refused", %{conn: conn} do
      owner = create_user()
      member = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "KeepMe", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)

      conn = conn |> auth_conn(member) |> delete("/api/v1/groups/#{group.id}")

      assert %{"error" => "not_admin"} = json_response(conn, 403)
      assert Groups.get_group(group.id)
    end

    test "a group that does not exist is not found", %{conn: conn} do
      conn = conn |> auth_conn(create_user()) |> delete("/api/v1/groups/#{Ecto.UUID.generate()}")

      assert %{"error" => "not_found"} = json_response(conn, 404)
    end
  end

  describe "POST /api/v1/groups/:id/leave" do
    test "member can leave group", %{conn: conn} do
      owner = create_user()
      member = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "LeaveMe", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)

      conn =
        conn
        |> auth_conn(member)
        |> post("/api/v1/groups/#{group.id}/leave")

      assert json_response(conn, 200)
      refute Groups.member?(group.id, member.id)
    end

    test "returns 404 when not a member", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "CantLeave", "type" => "public"})

      conn =
        conn
        |> auth_conn(other)
        |> post("/api/v1/groups/#{group.id}/leave")

      assert %{"error" => "not_member"} = json_response(conn, 404)
    end
  end

  # ---------------------------------------------------------------------------
  # Kick / Promote / Demote
  # ---------------------------------------------------------------------------

  describe "POST /api/v1/groups/:id/kick" do
    test "admin can kick a member", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "KickGrp", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/kick", %{target_user_id: target.id})

      assert json_response(conn, 200)
      refute Groups.member?(group.id, target.id)
    end

    test "non-admin cannot kick", %{conn: conn} do
      owner = create_user()
      member = create_user()
      target = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "NoKick", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)
      {:ok, _} = Groups.join_group(target.id, group.id)

      conn =
        conn
        |> auth_conn(member)
        |> post("/api/v1/groups/#{group.id}/kick", %{target_user_id: target.id})

      assert json_response(conn, 403)
    end
  end

  describe "POST /api/v1/groups/:id/promote" do
    test "admin can promote member", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "PromoGrp", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/promote", %{target_user_id: target.id})

      assert json_response(conn, 200)
      assert Groups.can_manage_group?(target.id, group.id)
    end

    test "answers 409 already_admin for an admin", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "PromoTwice", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)
      {:ok, _} = Groups.promote_member(owner.id, group.id, target.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/promote", %{target_user_id: target.id})

      assert json_response(conn, 409)["error"] == "already_admin"
    end
  end

  describe "POST /api/v1/groups/:id/demote" do
    test "admin can demote another admin", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "DemoGrp", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)
      {:ok, _} = Groups.promote_member(owner.id, group.id, target.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/demote", %{target_user_id: target.id})

      assert json_response(conn, 200)
      refute Groups.can_manage_group?(target.id, group.id)
    end

    test "answers 409 already_member for a plain member", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "DemoTwice", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/demote", %{target_user_id: target.id})

      assert json_response(conn, 409)["error"] == "already_member"
    end
  end

  # ---------------------------------------------------------------------------
  # Join Requests
  # ---------------------------------------------------------------------------

  describe "join request via POST /api/v1/groups/:id/join (private group)" do
    test "returns 201 when user already requested (idempotent)", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "DupReq", "type" => "private"})
      {:ok, _} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(other)
        |> post("/api/v1/groups/#{group.id}/join")

      assert json_response(conn, 201)
    end

    # It was 403: every refusal of a request to join answered alike.
    test "a member asking to join answers 409 already_member", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "InAlready", "type" => "private"})

      conn = conn |> auth_conn(owner) |> post("/api/v1/groups/#{group.id}/join")

      assert %{"error" => "already_member"} = json_response(conn, 409)
    end
  end

  describe "GET /api/v1/groups/:id/join_requests" do
    test "admin can list pending requests", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "ListReq", "type" => "private"})
      {:ok, _} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> get("/api/v1/groups/#{group.id}/join_requests")

      assert %{"data" => [%{"status" => "pending"}]} = json_response(conn, 200)
    end
  end

  describe "POST /api/v1/groups/:id/join_requests/:request_id/approve" do
    test "admin approves join request", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "ApprReq", "type" => "private"})
      {:ok, request} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/join_requests/#{request.id}/approve")

      assert json_response(conn, 200)
      assert Groups.member?(group.id, other.id)
    end
  end

  describe "POST /api/v1/groups/:id/join_requests/:request_id/reject" do
    test "admin rejects join request", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "RejReq", "type" => "private"})
      {:ok, request} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/join_requests/#{request.id}/reject")

      assert %{"status" => "rejected"} = json_response(conn, 200)["data"]
    end
  end

  describe "DELETE /api/v1/groups/:id/join_requests/:request_id (cancel)" do
    test "user can cancel own pending request", %{conn: conn} do
      owner = create_user()
      other = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "CnclReq", "type" => "private"})
      {:ok, request} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(other)
        |> delete("/api/v1/groups/#{group.id}/join_requests/#{request.id}")

      assert json_response(conn, 200)
      assert Groups.list_user_pending_requests(other.id) == []
    end

    test "cannot cancel another user's request", %{conn: conn} do
      owner = create_user()
      other = create_user()
      third = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "NoCncl", "type" => "private"})
      {:ok, request} = Groups.request_join(other.id, group.id)

      conn =
        conn
        |> auth_conn(third)
        |> delete("/api/v1/groups/#{group.id}/join_requests/#{request.id}")

      assert json_response(conn, 403)
    end
  end

  # ---------------------------------------------------------------------------
  # Members
  # ---------------------------------------------------------------------------

  describe "GET /api/v1/groups/:id/members" do
    test "lists group members", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Mems"})

      conn = get(conn, "/api/v1/groups/#{group.id}/members")
      assert %{"data" => [_owner], "meta" => meta} = json_response(conn, 200)
      assert %{"total_count" => 1, "page" => 1} = meta
    end

    test "tells presence to members and the avatar to anyone signed in", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Seen"})
      {:ok, _} = Gamend.Accounts.set_user_online(owner.id)

      row = fn conn ->
        assert %{"data" => [row]} =
                 conn |> get("/api/v1/groups/#{group.id}/members") |> json_response(200)

        row
      end

      assert %{"is_online" => true, "profile_url" => "/icons/" <> _} =
               row.(auth_conn(conn, owner))

      assert %{
               "is_online" => false,
               "last_seen_at" => "1970-01-01T00:00:00Z",
               "profile_url" => "/icons/" <> _
             } = row.(auth_conn(conn, create_user()))

      assert %{
               "is_online" => false,
               "last_seen_at" => "1970-01-01T00:00:00Z",
               "profile_url" => ""
             } = row.(conn)
    end
  end

  # ---------------------------------------------------------------------------
  # My Groups
  # ---------------------------------------------------------------------------

  describe "GET /api/v1/groups/me" do
    test "returns user's groups", %{conn: conn} do
      user = create_user()
      {:ok, _} = Groups.create_group(user.id, %{"title" => "Mine1"})

      conn =
        conn
        |> auth_conn(user)
        |> get("/api/v1/groups/me")

      assert %{"data" => [%{"title" => "Mine1"}], "meta" => %{"total_count" => 1}} =
               json_response(conn, 200)
    end

    test "returns an empty creator_id for a system group", %{conn: conn} do
      user = create_user()
      {:ok, group} = Groups.create_group(user.id, %{"title" => "SystemGroup"})

      group
      |> Ecto.Changeset.change(%{creator_id: nil})
      |> Repo.update!()

      conn =
        conn
        |> auth_conn(user)
        |> get("/api/v1/groups/me")

      # A string, not a -1 sentinel: the contract types creator_id as a
      # string, and a number here would fail to assign in typed clients.
      assert %{"data" => [%{"creator_id" => "", "creator_name" => ""}]} = json_response(conn, 200)
    end

    test "returns empty list when user has no groups", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> get("/api/v1/groups/me")

      assert %{"data" => []} = json_response(conn, 200)
    end
  end

  # ---------------------------------------------------------------------------
  # Invite / Accept Invite
  # ---------------------------------------------------------------------------

  describe "POST /api/v1/groups/:id/invite" do
    test "admin can invite user to group", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "InvAPI", "type" => "hidden"})

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/invite", %{target_user_id: target.id})

      assert %{"status" => "invited"} = json_response(conn, 200)["data"]
    end

    test "answers 409 already_member for a member", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "InvMember", "type" => "public"})
      {:ok, _} = Groups.join_group(target.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/invite", %{target_user_id: target.id})

      assert json_response(conn, 409)["error"] == "already_member"
    end

    test "auto-approves pending join request via invite endpoint", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)

      {:ok, group} =
        Groups.create_group(owner.id, %{"title" => "AutoAPI", "type" => "private"})

      {:ok, _request} = Groups.request_join(target.id, group.id)

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/invite", %{target_user_id: target.id})

      assert %{"status" => "request_approved"} = json_response(conn, 200)["data"]
      assert Groups.member?(group.id, target.id)
    end

    test "non-admin cannot invite", %{conn: conn} do
      owner = create_user()
      non_admin = create_user()
      target = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "NoInvAPI", "type" => "hidden"})

      conn =
        conn
        |> auth_conn(non_admin)
        |> post("/api/v1/groups/#{group.id}/invite", %{target_user_id: target.id})

      assert %{"error" => "not_admin"} = json_response(conn, 403)
    end
  end

  describe "POST /api/v1/groups/invitations/:invite_id/accept" do
    test "user can accept invite and join hidden group", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "AccInv", "type" => "hidden"})
      {:ok, invite} = Groups.invite_to_group(owner.id, group.id, target.id)

      conn =
        conn
        |> auth_conn(target)
        |> post("/api/v1/groups/invitations/#{invite.id}/accept")

      assert json_response(conn, 200)
      assert Groups.member?(group.id, target.id)
    end

    test "returns not_found for unknown invite_id", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> post("/api/v1/groups/invitations/00000000-0000-0000-0000-000000000000/accept")

      assert %{"error" => "not_found"} = json_response(conn, 404)
    end
  end

  describe "POST /api/v1/groups/invitations/:invite_id/decline" do
    test "user can decline invite", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "DecInv", "type" => "hidden"})
      {:ok, invite} = Groups.invite_to_group(owner.id, group.id, target.id)

      conn =
        conn
        |> auth_conn(target)
        |> post("/api/v1/groups/invitations/#{invite.id}/decline")

      assert %{"ok" => true} = json_response(conn, 200)
      refute Groups.member?(group.id, target.id)
    end

    test "returns not_found for unknown invite_id", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> post("/api/v1/groups/invitations/00000000-0000-0000-0000-000000000000/decline")

      assert %{"error" => "not_found"} = json_response(conn, 404)
    end
  end

  # ---------------------------------------------------------------------------
  # Sent Invitations
  # ---------------------------------------------------------------------------

  describe "GET /api/v1/groups/sent_invitations" do
    test "lists invitations sent by user", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "InvGrp", "type" => "hidden"})
      {:ok, _} = Groups.invite_to_group(owner.id, group.id, target.id)

      conn =
        conn
        |> auth_conn(owner)
        |> get("/api/v1/groups/sent_invitations")

      assert %{"data" => [%{"group_title" => "InvGrp", "recipient_id" => _}]} =
               json_response(conn, 200)
    end

    test "returns empty when no invitations sent", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> get("/api/v1/groups/sent_invitations")

      assert %{"data" => [], "meta" => %{"total_count" => 0}} = json_response(conn, 200)
    end
  end

  describe "DELETE /api/v1/groups/sent_invitations/:invite_id (cancel_invite)" do
    test "sender can cancel their own invitation", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "CnclInv", "type" => "hidden"})
      {:ok, _} = Groups.invite_to_group(owner.id, group.id, target.id)

      [%{id: inv_id}] = Groups.list_sent_invitations(owner.id)

      conn =
        conn
        |> auth_conn(owner)
        |> delete("/api/v1/groups/sent_invitations/#{inv_id}")

      assert %{"ok" => true} = json_response(conn, 200)
      assert Groups.list_sent_invitations(owner.id) == []
    end

    test "cannot cancel another user's invitation", %{conn: conn} do
      owner = create_user()
      target = create_user()
      :ok = AccountsFixtures.befriend(owner, target)
      third = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "NoCancel", "type" => "hidden"})
      {:ok, _} = Groups.invite_to_group(owner.id, group.id, target.id)

      [%{id: inv_id}] = Groups.list_sent_invitations(owner.id)

      conn =
        conn
        |> auth_conn(third)
        |> delete("/api/v1/groups/sent_invitations/#{inv_id}")

      assert json_response(conn, 403)
    end

    test "returns 404 for non-existent invitation", %{conn: conn} do
      user = create_user()

      conn =
        conn
        |> auth_conn(user)
        |> delete("/api/v1/groups/sent_invitations/00000000-0000-0000-0000-000000000000")

      assert json_response(conn, 404)
    end

    test "returns 401 without auth", %{conn: conn} do
      conn = delete(conn, "/api/v1/groups/sent_invitations/1")
      assert conn.status == 401
    end
  end

  describe "GET /api/v1/groups/invitations" do
    test "returns an empty page when there are none", %{conn: conn} do
      conn =
        conn
        |> auth_conn(create_user())
        |> get("/api/v1/groups/invitations")

      assert %{"data" => [], "meta" => %{"total_count" => 0}} = json_response(conn, 200)
    end
  end

  describe "refusals answered by their reason" do
    # It was 409, the status of the slug clash beside it.
    test "creating past the cap on groups created answers 403", %{conn: conn} do
      previous = Application.get_env(:gamend_core, Gamend.Limits, [])
      on_exit(fn -> Application.put_env(:gamend_core, Gamend.Limits, previous) end)

      Application.put_env(
        :gamend_core,
        Gamend.Limits,
        Keyword.merge(previous, max_groups_created_per_user: 1)
      )

      user = create_user()
      {:ok, _} = Groups.create_group(user.id, %{"title" => "Only One"})

      conn = conn |> auth_conn(user) |> post("/api/v1/groups", %{title: "One Too Many"})

      assert %{"error" => "too_many_groups_created"} = json_response(conn, 403)
    end

    # It crashed: only an atom reason had a clause.
    test "a create a hook refuses answers 403 rejected, in the hook's words", %{conn: conn} do
      user = create_user()
      refuse_group_changes()

      conn = conn |> auth_conn(user) |> post("/api/v1/groups", %{title: "Refused"})

      assert %{"error" => "rejected", "message" => "No new guilds this season"} =
               json_response(conn, 403)
    end

    # It was 422, with the hook's reason as the code.
    test "an update a hook refuses answers 403 rejected", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Kept"})
      refuse_group_changes()

      conn = conn |> auth_conn(owner) |> patch("/api/v1/groups/#{group.id}", %{title: "Changed"})

      assert %{"error" => "rejected", "message" => ":update_blocked"} = json_response(conn, 403)
      assert Groups.get_group(group.id).title == "Kept"
    end

    # It was 403 `rejected` with the hook's words dropped.
    test "a delete a hook refuses answers 403 rejected, in the hook's words", %{conn: conn} do
      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Standing"})
      refuse_group_changes()

      conn = conn |> auth_conn(owner) |> delete("/api/v1/groups/#{group.id}")

      assert %{"error" => "rejected", "message" => "The hall is closed"} =
               json_response(conn, 403)

      assert Groups.get_group(group.id)
    end

    # It was 403 with the hook's reason as the code.
    test "a kick a hook refuses answers 403 rejected", %{conn: conn} do
      owner = create_user()
      member = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "NoKicks", "type" => "public"})
      {:ok, _} = Groups.join_group(member.id, group.id)
      refuse_group_changes()

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/kick", %{target_user_id: member.id})

      assert %{"error" => "rejected", "message" => ":kick_blocked"} = json_response(conn, 403)
      assert Groups.member?(group.id, member.id)
    end
  end

  describe "group icons" do
    setup do
      dir = Path.join(System.tmp_dir!(), "gs_icon_test_#{System.unique_integer([:positive])}")
      old = Application.get_env(:gamend_core, Gamend.Storage.Local)
      Application.put_env(:gamend_core, Gamend.Storage.Local, dir: dir)

      on_exit(fn ->
        File.rm_rf(dir)
        if old, do: Application.put_env(:gamend_core, Gamend.Storage.Local, old)
      end)

      owner = create_user()
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Iconic", "type" => "public"})
      %{owner: owner, group: group}
    end

    test "admin gets an upload ticket", %{conn: conn, owner: owner, group: group} do
      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/icon/upload_url", %{"content_type" => "image/png"})

      body = json_response(conn, 200)["data"]
      assert String.starts_with?(body["key"], "icons/groups/#{group.id}/")
      assert String.ends_with?(body["key"], ".png")
    end

    test "non-admin members cannot request a ticket or set the icon", %{
      conn: conn,
      group: group
    } do
      outsider = create_user()

      conn1 =
        conn
        |> auth_conn(outsider)
        |> post("/api/v1/groups/#{group.id}/icon/upload_url", %{"content_type" => "image/png"})

      assert json_response(conn1, 403)["error"] == "not_admin"

      conn2 =
        build_conn()
        |> auth_conn(outsider)
        |> post("/api/v1/groups/#{group.id}/icon", %{"key" => "icons/groups/#{group.id}/x.png"})

      assert json_response(conn2, 403)["error"] == "not_admin"
    end

    test "confirming an uploaded key sets icon_url", %{conn: conn, owner: owner, group: group} do
      key = "icons/groups/#{group.id}/icon.png"
      {:ok, _} = Gamend.Storage.put(key, png(), content_type: "image/png")

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/icon", %{"key" => key})

      body = json_response(conn, 200)["data"]
      assert body["icon_url"] == Gamend.Storage.url(key)
    end

    test "rejects keys outside the group's icon prefix", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, other} = Groups.create_group(create_user().id, %{"title" => "Other"})
      key = "icons/groups/#{other.id}/icon.png"
      {:ok, _} = Gamend.Storage.put(key, png(), content_type: "image/png")

      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/icon", %{"key" => key})

      assert json_response(conn, 403)["error"] == "key_not_owned"
    end

    # It was 422 `invalid_data`, whatever the reason.
    test "an icon a hook refuses answers 403 rejected", %{conn: conn, owner: owner, group: group} do
      key = "icons/groups/#{group.id}/icon.png"
      {:ok, _} = Gamend.Storage.put(key, png(), content_type: "image/png")
      refuse_group_changes()

      conn = conn |> auth_conn(owner) |> post("/api/v1/groups/#{group.id}/icon", %{"key" => key})

      assert %{"error" => "rejected", "message" => ":update_blocked"} = json_response(conn, 403)
      assert Groups.get_group(group.id).icon_url == group.icon_url
    end

    test "rejects a key that was never uploaded", %{conn: conn, owner: owner, group: group} do
      conn =
        conn
        |> auth_conn(owner)
        |> post("/api/v1/groups/#{group.id}/icon", %{
          "key" => "icons/groups/#{group.id}/ghost.png"
        })

      assert json_response(conn, 400)["error"] == "object_not_found"
    end
  end

  # Confirm re-checks the stored bytes, so a placeholder string is no longer an
  # image as far as the server is concerned.
  defp png, do: <<0x89, "PNG\r\n", 0x1A, "\n", "rest-of-the-file">>

  describe "GET /api/v1/groups/by_slug/:owner/:slug" do
    setup do
      owner = create_user()
      %{owner: owner, owner_name: Gamend.Accounts.get_user!(owner.id).username}
    end

    test "answers the group the link names", %{conn: conn, owner: owner, owner_name: name} do
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Slug Guild"})

      resp = conn |> get("/api/v1/groups/by_slug/#{name}/#{group.slug}") |> json_response(200)
      assert resp["data"]["id"] == group.id

      for path <- ["#{name}/nope", "nobody-here/#{group.slug}"] do
        assert conn |> get("/api/v1/groups/by_slug/#{path}") |> json_response(404)
      end
    end

    test "a hidden group is not found for anyone outside it",
         %{conn: conn, owner: owner, owner_name: name} do
      {:ok, group} = Groups.create_group(owner.id, %{"title" => "Secret", "type" => "hidden"})
      path = "/api/v1/groups/by_slug/#{name}/#{group.slug}"

      assert conn |> get(path) |> json_response(404)
      assert conn |> auth_conn(create_user()) |> get(path) |> json_response(404)

      resp = conn |> auth_conn(owner) |> get(path) |> json_response(200)
      assert resp["data"]["id"] == group.id
    end
  end

  describe "GET /api/v1/groups/join_requests/me" do
    test "lists the caller's own pending requests, newest first", %{conn: conn} do
      owner = create_user()
      me = create_user()

      [first, second, rejected] =
        for title <- ["First", "Second", "Rejected"] do
          {:ok, group} = Groups.create_group(owner.id, %{"title" => title, "type" => "private"})
          {:ok, request} = Groups.request_join(me.id, group.id)
          {:ok, _} = Groups.request_join(create_user().id, group.id)
          request
        end

      {:ok, _} = Groups.reject_join_request(owner.id, rejected.id)

      resp =
        conn
        |> auth_conn(me)
        |> get("/api/v1/groups/join_requests/me", %{page_size: 1})
        |> json_response(200)

      assert [%{"id" => id, "group_title" => "Second", "status" => "pending"} = row] =
               resp["data"]

      assert id == second.id
      assert row["group_id"] == second.group_id
      assert row["user_id"] == me.id
      assert %{"total_count" => 2, "has_more" => true} = resp["meta"]

      # What it answers is what cancelling takes.
      assert conn
             |> auth_conn(me)
             |> delete("/api/v1/groups/#{row["group_id"]}/join_requests/#{row["id"]}")
             |> json_response(200)

      resp =
        conn |> auth_conn(me) |> get("/api/v1/groups/join_requests/me") |> json_response(200)

      assert Enum.map(resp["data"], & &1["id"]) == [first.id]
    end

    test "requires authentication", %{conn: conn} do
      assert conn |> get("/api/v1/groups/join_requests/me") |> json_response(401)
    end
  end
end
