defmodule GamendWeb.Api.V1.GroupRolesControllerTest do
  @moduledoc """
  Group roles over HTTP: the list of them, giving a member one (a player's
  route and the admin API's), what each role may call, and what the group says
  about the caller. Every answer also passes `GamendWeb.ResponseContract`.
  """
  use GamendWeb.ConnCase, async: false

  import Gamend.GroupRolesFixtures

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Groups
  alias Gamend.Hooks.Declarations
  alias GamendWeb.Auth.Guardian

  setup do
    _first = AccountsFixtures.user_fixture()
    owner = AccountsFixtures.user_fixture()

    {:ok, group} =
      Groups.create_group(owner.id, %{
        "title" => "Roles #{System.unique_integer([:positive])}",
        "type" => "private"
      })

    %{owner: owner, group: group}
  end

  defp as(user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  defp with_role(group, role) do
    user = AccountsFixtures.user_fixture()
    member_fixture(group.id, user.id, role)
    user
  end

  defp set_role(user, group, target, role),
    do:
      post(as(user), "/api/v1/groups/#{group.id}/role", %{target_user_id: target.id, role: role})

  defp role_of(group, user), do: Groups.get_membership(group.id, user.id).role

  describe "GET /api/v1/groups/roles" do
    test "is admin and member where nothing is declared", %{owner: owner} do
      body = owner |> as() |> get("/api/v1/groups/roles") |> json_response(200)
      assert [%{"role" => "admin"}, %{"role" => "member", "permissions" => []}] = body["data"]
      assert body["meta"]["total_count"] == 2
    end

    test "lists the declared ones between them, highest first, a page at a time", %{owner: owner} do
      declare_group_roles()
      body = owner |> as() |> get("/api/v1/groups/roles") |> json_response(200)
      assert Enum.map(body["data"], & &1["role"]) == ~w(admin officer vice_leader member)

      assert %{"title" => "Vice leader", "permissions" => permissions} =
               Enum.at(body["data"], 2)

      assert Enum.sort(permissions) == ~w(approve_requests invite)

      page =
        owner |> as() |> get("/api/v1/groups/roles", %{page: 2, page_size: 3})

      assert [%{"role" => "member"}] = json_response(page, 200)["data"]
    end

    test "takes a signed-in caller" do
      assert build_conn() |> get("/api/v1/groups/roles") |> json_response(401)
    end
  end

  describe "POST /api/v1/groups/:id/role" do
    setup :declare_group_roles

    test "an admin gives a role, and the member says what it may do", ctx do
      member = with_role(ctx.group, "member")
      body = ctx.owner |> set_role(ctx.group, member, "vice_leader") |> json_response(200)
      assert %{"role" => "vice_leader", "permissions" => permissions} = body["data"]
      assert Enum.sort(permissions) == ~w(approve_requests invite)
      assert role_of(ctx.group, member) == "vice_leader"
    end

    test "refuses by permission and by rank", ctx do
      officer = with_role(ctx.group, "officer")
      vice = with_role(ctx.group, "vice_leader")
      member = with_role(ctx.group, "member")

      for {actor, target, role, error} <- [
            {vice, member, "vice_leader", "not_admin"},
            {officer, ctx.owner, "member", "outranked"},
            {officer, member, "officer", "outranked"},
            {officer, officer, "member", "cannot_change_own_role"}
          ] do
        assert actor
               |> set_role(ctx.group, target, role)
               |> json_response(403)
               |> Map.get("error") ==
                 error
      end

      assert officer |> set_role(ctx.group, member, "vice_leader") |> json_response(200)
    end

    test "answers the rest of what is wrong", ctx do
      member = with_role(ctx.group, "member")
      stranger = AccountsFixtures.user_fixture()
      path = "/api/v1/groups/#{ctx.group.id}/role"

      assert ctx.owner |> set_role(ctx.group, member, "emperor") |> json_response(422) ==
               %{"error" => "unknown_role"}

      assert ctx.owner |> set_role(ctx.group, member, "member") |> json_response(409) ==
               %{"error" => "already_has_role"}

      assert ctx.owner |> set_role(ctx.group, stranger, "officer") |> json_response(404)

      for params <- [%{role: "officer"}, %{target_user_id: member.id}] do
        assert ctx.owner |> as() |> post(path, params) |> json_response(422) |> Map.get("error") ==
                 "validation_failed"
      end

      assert build_conn() |> post(path, %{}) |> json_response(401)
    end

    test "a hook refuses it", ctx do
      Application.put_env(:gamend_core, :test_role_veto, {:error, :not_this_season})
      member = with_role(ctx.group, "member")
      assert ctx.owner |> set_role(ctx.group, member, "officer") |> json_response(403)
      assert role_of(ctx.group, member) == "member"
    end
  end

  describe "POST /api/v1/admin/groups/:id/role" do
    setup :declare_group_roles

    setup do
      {:ok, admin} = Accounts.update_user(AccountsFixtures.user_fixture(), %{is_admin: true})
      %{admin: admin}
    end

    test "gives a role from outside the group, the last admin excepted", ctx do
      member = with_role(ctx.group, "member")
      path = "/api/v1/admin/groups/#{ctx.group.id}/role"
      call = fn params -> ctx.admin |> as() |> post(path, params) end

      assert %{"data" => %{"role" => "officer"}} =
               json_response(call.(%{target_user_id: member.id, role: "officer"}), 200)

      assert json_response(call.(%{target_user_id: member.id, role: "officer"}), 409)
      assert json_response(call.(%{target_user_id: member.id, role: "emperor"}), 422)
      assert json_response(call.(%{target_user_id: member.id}), 422)
      assert json_response(call.(%{role: "officer"}), 422)
      assert json_response(call.(%{target_user_id: ctx.admin.id, role: "officer"}), 404)

      assert json_response(call.(%{target_user_id: ctx.owner.id, role: "member"}), 403)[
               "error"
             ] == "last_admin"
    end

    test "is for the site's admins", ctx do
      assert ctx.owner
             |> as()
             |> post("/api/v1/admin/groups/#{ctx.group.id}/role", %{})
             |> json_response(403)
    end
  end

  describe "what the group says of its reader" do
    setup :declare_group_roles

    test "their role and permissions, on the group and in their list", ctx do
      vice = with_role(ctx.group, "vice_leader")

      for path <- ["/api/v1/groups/#{ctx.group.id}"] do
        data = vice |> as() |> get(path) |> json_response(200) |> Map.get("data")
        assert data["my_role"] == "vice_leader"
        assert Enum.sort(data["my_permissions"]) == ~w(approve_requests invite)
      end

      assert [%{"my_role" => "vice_leader"}] =
               vice |> as() |> get("/api/v1/groups/me") |> json_response(200) |> Map.get("data")

      assert %{"my_role" => "", "my_permissions" => []} =
               AccountsFixtures.user_fixture()
               |> as()
               |> get("/api/v1/groups/#{ctx.group.id}")
               |> json_response(200)
               |> Map.get("data")
    end

    test "a role nobody declares any more reads as member", ctx do
      old = with_role(ctx.group, "vice_leader")
      Application.put_env(:gamend_core, :host_hook_modules, [])
      Declarations.refresh([])

      assert %{"my_role" => "member", "my_permissions" => []} =
               old
               |> as()
               |> get("/api/v1/groups/#{ctx.group.id}")
               |> json_response(200)
               |> Map.get("data")
    end
  end

  describe "what each role may call" do
    setup :declare_group_roles

    test "a vice leader reads and approves requests, and edits, kicks and deletes nothing", ctx do
      vice = with_role(ctx.group, "vice_leader")
      member = with_role(ctx.group, "member")
      asking = AccountsFixtures.user_fixture()
      {:ok, request} = Groups.request_join(asking.id, ctx.group.id)
      base = "/api/v1/groups/#{ctx.group.id}"

      assert member |> as() |> get(base <> "/join_requests") |> json_response(403)
      assert vice |> as() |> get(base <> "/join_requests") |> json_response(200)
      assert vice |> as() |> post(base <> "/join_requests/#{request.id}/approve") |> response(200)
      assert vice |> as() |> get(base <> "/invites") |> json_response(200)

      assert vice |> as() |> patch(base, %{title: "Mine"}) |> json_response(403)
      assert vice |> as() |> delete(base) |> json_response(403)

      assert vice
             |> as()
             |> post(base <> "/kick", %{target_user_id: member.id})
             |> json_response(403)
    end
  end

  describe "group mutes" do
    setup :declare_group_roles

    defp mute(user, group, target),
      do: post(as(user), "/api/v1/groups/#{group.id}/mute", %{target_user_id: target.id})

    test "take the permission and a rank above", ctx do
      officer = with_role(ctx.group, "officer")
      vice = with_role(ctx.group, "vice_leader")

      assert json_response(mute(vice, ctx.group, officer), 403)["error"] == "not_group_admin"
      assert json_response(mute(officer, ctx.group, ctx.owner), 403)["error"] == "outranked"
      assert mute(officer, ctx.group, vice).status in 200..201
    end

    test "one muted does not lift it themselves", ctx do
      officer = with_role(ctx.group, "officer")
      assert mute(ctx.owner, ctx.group, officer).status in 200..201

      assert officer
             |> as()
             |> post("/api/v1/groups/#{ctx.group.id}/unmute", %{target_user_id: officer.id})
             |> json_response(403)
             |> Map.get("error") == "outranked"
    end
  end
end
