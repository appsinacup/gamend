defmodule GamendWeb.GroupRolesLiveTest do
  @moduledoc """
  Declared group roles on the pages: what the groups tab offers each role, the
  form that gives one, and Admin → Groups.
  """
  use GamendWeb.ConnCase, async: false

  import Gamend.GroupRolesFixtures
  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Groups

  setup do
    {:ok, admin} = Accounts.update_user(AccountsFixtures.user_fixture(), %{is_admin: true})
    owner = AccountsFixtures.user_fixture()

    {:ok, group} =
      Groups.create_group(owner.id, %{
        "title" => "Roles #{System.unique_integer([:positive])}",
        "type" => "private"
      })

    %{admin: admin, owner: owner, group: group}
  end

  defp with_role(group, role) do
    user = AccountsFixtures.user_fixture()
    member_fixture(group.id, user.id, role)
    user
  end

  defp tab(conn, user, group) do
    {:ok, view, _html} =
      conn |> log_in_user(user) |> live("/users/settings?tab=groups&group=#{group.id}")

    view
  end

  defp role_of(group, user), do: Groups.get_membership(group.id, user.id).role
  defp button(event, user), do: "button[phx-click='#{event}'][phx-value-user_id='#{user.id}']"

  test "with none declared, an admin has Promote and Demote as before", ctx do
    member = with_role(ctx.group, "member")
    view = tab(ctx.conn, ctx.owner, ctx.group)
    refute has_element?(view, "#group-role-#{member.id}")
    view |> element(button("group_promote", member)) |> render_click()
    assert role_of(ctx.group, member) == "admin"
    view |> element(button("group_demote", member)) |> render_click()
    assert role_of(ctx.group, member) == "member"
  end

  describe "the groups tab with declared roles" do
    setup :declare_group_roles

    test "an admin gives a member a role, kept by Save", ctx do
      member = with_role(ctx.group, "member")
      view = tab(ctx.conn, ctx.owner, ctx.group)
      refute has_element?(view, button("group_promote", member))

      view |> form("#group-role-#{member.id}", %{role: "vice_leader"}) |> render_submit()
      assert role_of(ctx.group, member) == "vice_leader"
      assert has_element?(view, "#group-role-#{member.id} option[selected]", "Vice leader")
      refute has_element?(view, "#group-role-#{ctx.owner.id}")
    end

    test "an officer acts on those below, with roles below theirs", ctx do
      officer = with_role(ctx.group, "officer")
      member = with_role(ctx.group, "member")
      view = tab(ctx.conn, officer, ctx.group)

      assert has_element?(view, button("group_kick", member))
      refute has_element?(view, button("group_kick", ctx.owner))
      refute has_element?(view, "#group-role-#{ctx.owner.id}")
      assert has_element?(view, "#group-role-#{member.id} option[value=vice_leader]")
      refute has_element?(view, "#group-role-#{member.id} option[value=officer]")

      # What the page does not offer is refused all the same.
      render_click(view, "group_set_role", %{
        "group_id" => ctx.group.id,
        "user_id" => member.id,
        "role" => "admin"
      })

      assert role_of(ctx.group, member) == "member"
    end

    test "a vice leader answers requests and invites, and edits nothing", ctx do
      vice = with_role(ctx.group, "vice_leader")
      member = with_role(ctx.group, "member")
      asking = AccountsFixtures.user_fixture()
      {:ok, request} = Groups.request_join(asking.id, ctx.group.id)
      view = tab(ctx.conn, vice, ctx.group)

      refute has_element?(view, button("group_kick", member))
      refute has_element?(view, "button[phx-click='group_toggle_edit']")
      render_click(view, "group_toggle_edit", %{})
      refute has_element?(view, "#group-edit-form")

      view
      |> element(
        "button[phx-click='group_approve_request'][phx-value-request_id='#{request.id}']"
      )
      |> render_click()

      assert Groups.member?(ctx.group.id, asking.id)
    end

    test "a member given a role is offered what it does, without a reload", ctx do
      member = with_role(ctx.group, "member")
      {:ok, _} = Groups.request_join(AccountsFixtures.user_fixture().id, ctx.group.id)
      view = tab(ctx.conn, member, ctx.group)
      refute has_element?(view, "button[phx-click='group_approve_request']")

      {:ok, _} = Groups.set_member_role(ctx.owner.id, ctx.group.id, member.id, "vice_leader")
      assert has_element?(view, "button[phx-click='group_approve_request']")

      {:ok, _} = Groups.set_member_role(ctx.owner.id, ctx.group.id, member.id, "member")
      refute has_element?(view, "button[phx-click='group_approve_request']")
    end
  end

  describe "Admin → Groups" do
    setup :declare_group_roles

    test "lists the roles and gives a member one", ctx do
      member = with_role(ctx.group, "member")
      {:ok, view, _html} = ctx.conn |> log_in_user(ctx.admin) |> live(~p"/admin/groups")
      assert has_element?(view, "#group-role-vice_leader", "approve_requests, invite")

      render_click(view, "view_members", %{"id" => ctx.group.id})
      view |> form("#member-role-#{member.id}", %{role: "officer"}) |> render_submit()
      assert role_of(ctx.group, member) == "officer"

      view |> form("#member-role-#{ctx.owner.id}", %{role: "member"}) |> render_submit()
      assert role_of(ctx.group, ctx.owner) == "admin"
    end
  end
end
