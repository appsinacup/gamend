defmodule Gamend.GroupsRolesTest do
  use Gamend.DataCase, async: false

  import ExUnit.CaptureLog
  import Gamend.GroupRolesFixtures

  alias Gamend.AccountsFixtures
  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Groups.Roles
  alias Gamend.Hooks.Declarations
  alias Gamend.Notifications

  defp role(group, user), do: Groups.get_membership(group.id, user.id).role

  defp types(user),
    do: user.id |> Notifications.list_notifications() |> Enum.map(& &1.metadata["type"])

  defp befriend(a, b) do
    {:ok, request} = Friends.create_request(a.id, b.id)
    {:ok, _} = Friends.accept_friend_request(request.id, b)
  end

  defp private_group(owner) do
    {:ok, group} =
      Groups.create_group(owner.id, %{
        "title" => "G#{System.unique_integer([:positive])}",
        "type" => "private"
      })

    group
  end

  setup do
    [admin, officer, vice, member, outsider] =
      for _ <- 1..5, do: AccountsFixtures.user_fixture()

    %{admin: admin, officer: officer, vice: vice, member: member, outsider: outsider}
  end

  describe "with no role declared" do
    test "there is admin, who may everything, and member, who may nothing", ctx do
      group = private_group(ctx.admin)
      member_fixture(group.id, ctx.member.id, "member")

      assert ["admin", "member"] = Enum.map(Groups.roles(), & &1.name)
      refute Roles.custom?()

      assert Groups.permissions(ctx.admin, group) ==
               ~w(edit invite approve_requests kick mute manage_roles delete)

      assert Groups.permissions(ctx.member, group) == []
      assert Groups.permissions(ctx.outsider, group) == []
      assert Groups.permissions(nil, group) == []

      assert {:error, :unknown_role} =
               Groups.set_member_role(ctx.admin.id, group.id, ctx.member.id, "vice_leader")
    end
  end

  describe "declaring" do
    test "a bad role is dropped, a bad permission too, and a name's first wins" do
      defmodule First do
        def group_roles do
          [
            %{name: "scribe", permissions: ~w(edit fly)},
            %{name: "admin", permissions: []},
            %{name: "Bad Name", permissions: []},
            %{name: "listless", permissions: "edit"},
            :nonsense
          ]
        end
      end

      defmodule Second do
        def group_roles do
          [%{name: "scribe", permissions: ~w(delete)}, %{name: "herald", permissions: []}]
        end
      end

      on_exit(fn -> Declarations.refresh([]) end)

      log =
        capture_log(fn ->
          Declarations.refresh(
            for mod <- [First, Second],
                do: %{name: inspect(mod), status: :ok, hooks_module: mod}
          )
        end)

      assert log =~ "fly"
      assert log =~ "nonsense"

      assert [
               %{name: "admin", rank: 3},
               %{name: "scribe", label: "Scribe", rank: 2, permissions: ["edit"]},
               %{name: "herald", rank: 1, permissions: []},
               %{name: "member", rank: 0}
             ] = Groups.roles()
    end

    test "a client cannot call it" do
      assert :group_roles in Gamend.Hooks.internal_hooks()
      assert :before_group_role_change in Gamend.Hooks.internal_hooks()
      assert :after_group_role_changed in Gamend.Hooks.internal_hooks()
    end
  end

  describe "with roles declared" do
    setup :declare_group_roles

    setup ctx do
      group = private_group(ctx.admin)
      member_fixture(group.id, ctx.officer.id, "officer")
      member_fixture(group.id, ctx.vice.id, "vice_leader")
      member_fixture(group.id, ctx.member.id, "member")
      %{group: group}
    end

    test "a vice leader answers join requests, and hears of them", ctx do
      {:ok, request} = Groups.request_join(ctx.outsider.id, ctx.group.id)

      assert "group_join_request" in types(ctx.vice)
      assert "group_join_request" in types(ctx.admin)
      refute "group_join_request" in types(ctx.member)

      assert {:error, :not_admin} = Groups.list_join_requests(ctx.member.id, ctx.group.id)
      assert {:error, :not_admin} = Groups.approve_join_request(ctx.member.id, request.id)
      assert {:ok, [_]} = Groups.list_join_requests(ctx.vice.id, ctx.group.id)
      assert {:ok, _} = Groups.approve_join_request(ctx.vice.id, request.id)
      assert Groups.member?(ctx.group.id, ctx.outsider.id)
    end

    test "a vice leader does nothing their role does not say", ctx do
      %{vice: vice, member: member, group: group} = ctx

      assert {:error, :not_admin} = Groups.kick_member(vice.id, group.id, member.id)
      assert {:error, :not_admin} = Groups.update_group(vice.id, group.id, %{"title" => "Mine"})
      assert {:error, :not_admin} = Groups.set_icon_url(vice.id, group.id, "/x.png")
      assert {:error, :not_admin} = Groups.delete_group(vice.id, group.id)
      assert {:error, :not_admin} = Groups.promote_member(vice.id, group.id, member.id)
      assert {:error, :not_admin} = Groups.demote_member(vice.id, group.id, ctx.admin.id)
      refute Groups.can_manage_group?(vice, group)
    end

    test "an officer edits but does not delete", ctx do
      assert {:ok, _} =
               Groups.update_group(ctx.officer.id, ctx.group.id, %{"title" => "Renamed"})

      assert {:error, :not_admin} = Groups.delete_group(ctx.officer.id, ctx.group.id)
    end

    test "an officer acts only on those ranked below", ctx do
      %{officer: officer, group: group, outsider: peer} = ctx
      member_fixture(group.id, peer.id, "officer")

      for target <- [ctx.admin, peer] do
        assert {:error, :outranked} = Groups.kick_member(officer.id, group.id, target.id)

        assert {:error, :outranked} =
                 Groups.set_member_role(officer.id, group.id, target.id, "member")
      end

      assert {:error, :cannot_kick_self} = Groups.kick_member(officer.id, group.id, officer.id)

      assert {:error, :not_member} =
               Groups.kick_member(officer.id, group.id, Ecto.UUID.generate())

      assert {:ok, _} = Groups.kick_member(officer.id, group.id, ctx.vice.id)
    end

    test "an officer gives only roles ranked below their own", ctx do
      %{officer: officer, group: group, member: member} = ctx

      for role <- ["admin", "officer"] do
        assert {:error, :outranked} =
                 Groups.set_member_role(officer.id, group.id, member.id, role)
      end

      assert {:error, :outranked} = Groups.promote_member(officer.id, group.id, member.id)
      assert {:ok, _} = Groups.set_member_role(officer.id, group.id, member.id, "vice_leader")
      assert role(group, member) == "vice_leader"
      assert {:ok, _} = Groups.demote_member(officer.id, group.id, member.id)
      assert role(group, member) == "member"
    end

    test "nobody changes their own role, and a role is given once", ctx do
      %{admin: admin, group: group, vice: vice} = ctx

      assert {:error, :cannot_change_own_role} =
               Groups.set_member_role(admin.id, group.id, admin.id, "member")

      assert {:error, :cannot_promote_self} = Groups.promote_member(admin.id, group.id, admin.id)
      assert {:error, :cannot_demote_self} = Groups.demote_member(admin.id, group.id, admin.id)

      assert {:error, :already_has_role} =
               Groups.set_member_role(admin.id, group.id, vice.id, "vice_leader")

      assert {:error, :unknown_role} =
               Groups.set_member_role(admin.id, group.id, vice.id, "emperor")

      assert {:error, :not_member} =
               Groups.set_member_role(admin.id, group.id, ctx.outsider.id, "officer")
    end

    test "every change says the role; only an admin's says promoted or demoted", ctx do
      %{admin: admin, group: %{id: group_id}, member: %{id: id} = member} = ctx
      Groups.subscribe_group(group_id)

      {:ok, _} = Groups.set_member_role(admin.id, group_id, id, "vice_leader")
      assert_receive {:member_role_changed, ^group_id, ^id, "vice_leader"}
      refute_received {:member_promoted, _, _}
      assert "group_role_changed" in types(member)

      {:ok, _} = Groups.promote_member(admin.id, group_id, id)
      assert_receive {:member_role_changed, ^group_id, ^id, "admin"}
      assert_receive {:member_promoted, ^group_id, ^id}
      assert "group_promoted" in types(member)

      {:ok, _} = Groups.set_member_role(admin.id, group_id, id, "officer")
      assert_receive {:member_role_changed, ^group_id, ^id, "officer"}
      assert_receive {:member_demoted, ^group_id, ^id}
    end

    test "a hook hears of a change and can refuse it", ctx do
      %{admin: %{id: admin_id}, group: %{id: group_id} = group, member: %{id: id}} = ctx
      Application.put_env(:gamend_core, :test_role_listener, self())

      {:ok, _} = Groups.set_member_role(admin_id, group_id, id, "officer")
      assert_receive {:before_role_change, ^admin_id, ^id, ^group_id, "officer"}
      assert_receive {:role_changed, ^admin_id, ^id, ^group_id, "officer"}

      Application.put_env(:gamend_core, :test_role_veto, {:error, "no"})
      no = {:error, {:hook_rejected, "no"}}
      assert Groups.promote_member(admin_id, group_id, id) == no
      assert Groups.demote_member(admin_id, group_id, id) == no
      assert Groups.admin_set_member_role(group_id, id, "member") == no
      assert role(group, ctx.member) == "officer"
    end

    test "the operator gives any role, but the last admin stays one", ctx do
      %{admin: admin, group: group, member: member} = ctx

      assert {:error, :last_admin} = Groups.admin_set_member_role(group.id, admin.id, "officer")
      assert {:error, :unknown_role} = Groups.admin_set_member_role(group.id, member.id, "x")

      assert {:error, :not_member} =
               Groups.admin_set_member_role(group.id, ctx.outsider.id, "officer")

      assert {:ok, _} = Groups.admin_set_member_role(group.id, member.id, "admin")
      assert {:ok, _} = Groups.admin_set_member_role(group.id, admin.id, "officer")
      assert role(group, admin) == "officer"
      assert "group_role_changed" in types(admin)
    end

    test "the last admin leaves the group to the highest role, then the oldest", ctx do
      {:ok, _} = Groups.leave_group(ctx.admin.id, ctx.group.id)
      assert role(ctx.group, ctx.officer) == "admin"
      assert Groups.get_group(ctx.group.id).creator_id == ctx.officer.id

      {:ok, _} = Groups.leave_group(ctx.officer.id, ctx.group.id)
      assert role(ctx.group, ctx.vice) == "admin"
      {:ok, _} = Groups.leave_group(ctx.vice.id, ctx.group.id)
      assert role(ctx.group, ctx.member) == "admin"
    end

    test "deleting the last admin's account hands the group on as well", ctx do
      :ok = Groups.handle_user_deletion(ctx.admin.id)
      assert role(ctx.group, ctx.officer) == "admin"
    end

    test "a vice leader's invite link works while they may invite", ctx do
      assert {:error, :not_admin} = Groups.create_invite_link(ctx.member.id, ctx.group.id)
      {:ok, link} = Groups.create_invite_link(ctx.vice.id, ctx.group.id)
      assert Groups.get_invite_link_by_token(link.token)

      {:ok, _} = Groups.demote_member(ctx.admin.id, ctx.group.id, ctx.vice.id)
      refute Groups.get_invite_link_by_token(link.token)
    end

    test "inviting who asked to join approves them only for who may approve", ctx do
      {:ok, _} = Groups.request_join(ctx.outsider.id, ctx.group.id)
      befriend(ctx.vice, ctx.outsider)

      assert {:ok, :request_approved} =
               Groups.invite_to_group(ctx.vice.id, ctx.group.id, ctx.outsider.id)
    end

    test "a role nobody declares any more counts as member", ctx do
      %{admin: admin, group: group, vice: vice} = ctx
      Application.put_env(:gamend_core, :host_hook_modules, [])
      Declarations.refresh([])

      assert Groups.permissions(vice, group) == []
      assert Roles.get("vice_leader").name == "member"
      assert {:ok, _} = Groups.demote_member(admin.id, group.id, vice.id)
      assert role(group, vice) == "member"

      # And one still holding such a role can be left the group.
      {:ok, _} = Groups.kick_member(admin.id, group.id, vice.id)
      {:ok, _} = Groups.kick_member(admin.id, group.id, ctx.member.id)
      {:ok, _} = Groups.leave_group(admin.id, group.id)
      assert role(group, ctx.officer) == "admin"
    end
  end

  describe "a role that invites but does not approve" do
    defmodule Inviters do
      def group_roles, do: [%{name: "recruiter", permissions: ~w(invite)}]
    end

    setup do
      Application.put_env(:gamend_core, :host_hook_modules, [Inviters])
      Declarations.refresh([])

      on_exit(fn ->
        Application.delete_env(:gamend_core, :host_hook_modules)
        Declarations.refresh([])
      end)
    end

    test "sends an ordinary invite to who asked to join", ctx do
      group = private_group(ctx.admin)
      member_fixture(group.id, ctx.vice.id, "recruiter")
      befriend(ctx.vice, ctx.outsider)
      {:ok, _} = Groups.request_join(ctx.outsider.id, group.id)

      assert {:ok, %Gamend.Groups.GroupInvite{} = invite} =
               Groups.invite_to_group(ctx.vice.id, group.id, ctx.outsider.id)

      refute Groups.member?(group.id, ctx.outsider.id)
      assert {:ok, _} = Groups.accept_invite(ctx.outsider.id, invite.id)

      # The request they had is not left for an admin to answer.
      assert {:ok, []} = Groups.list_join_requests(ctx.admin.id, group.id)
    end
  end
end
