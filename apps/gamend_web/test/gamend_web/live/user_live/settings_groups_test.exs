defmodule GamendWeb.UserLive.SettingsGroupsTest do
  # The settings page's Groups tab (`UserLive.Settings.GroupsTab`): a group
  # created from the form (and refused when invalid), groups browsed and
  # filtered, a public one joined and left, a private one asked to join (the
  # request cancelled, or approved or rejected by its admin), an invite sent
  # from the member search and accepted, declined or cancelled, and a group's
  # members promoted, demoted and kicked by its admin, who edits it.
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Friends
  alias Gamend.Groups

  setup do
    # The first account is the site's admin; the players here are not.
    _first = AccountsFixtures.user_fixture()
    %{user: AccountsFixtures.user_fixture(), other: AccountsFixtures.user_fixture()}
  end

  defp page(conn, user, query \\ "") do
    {:ok, view, _html} = conn |> log_in_user(user) |> live("/users/settings?tab=groups" <> query)
    view
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns
  defp flash(view, key), do: Phoenix.Flash.get(assigns(view).flash, key)
  defp member?(group, user), do: Groups.get_membership(group.id, user.id) != nil

  # An invite goes only to a friend.
  defp friends!(a, b) do
    {:ok, request} = Friends.create_request(a, b.id)
    {:ok, _} = Friends.accept_friend_request(request.id, b)
  end

  defp group(owner, attrs \\ %{}) do
    {:ok, group} =
      Groups.create_group(
        owner.id,
        Map.merge(%{"title" => "crew-#{System.unique_integer([:positive])}"}, attrs)
      )

    group
  end

  test "a group is created from the form; an invalid one is refused", %{conn: conn, user: user} do
    view = page(conn, user)
    render_click(view, "groups_toggle_create", %{})
    assert assigns(view).groups_show_create

    render_change(view, "group_validate_create", %{"group" => %{"title" => ""}})
    refute assigns(view).create_group_form.source.valid?

    render_submit(view, "group_create", %{"group" => %{"title" => "", "type" => "public"}})
    assert flash(view, :error) == "Failed"

    render_submit(view, "group_create", %{"group" => %{"title" => "Sailors", "type" => "public"}})
    assert [{%{title: "Sailors"}, "admin"}] = assigns(view).my_groups
    refute assigns(view).groups_show_create
  end

  test "the form starts from a random name, its slug and an icon, which is picked", %{
    conn: conn,
    user: user
  } do
    view = page(conn, user, "&create=1")
    form = assigns(view).create_group_form
    assert form[:slug].value == Gamend.Slug.slugify(form[:title].value, "")
    assert Gamend.Icons.name(form[:icon_url].value) in Gamend.Icons.names()

    assert has_element?(
             view,
             ~s(#create-group-form input[name="group[icon_url]"][value="/icons/trophy.svg"])
           )

    params = %{
      "title" => form[:title].value,
      "type" => "public",
      "icon_url" => "/icons/trophy.svg"
    }

    render_submit(view, "group_create", %{"group" => params})
    assert [{%{icon_url: "/icons/trophy.svg"} = group, "admin"}] = assigns(view).my_groups
    assert render(view) =~ group.title
  end

  test "groups are browsed, filtered by title and type, and the filter cleared", %{
    conn: conn,
    user: user,
    other: other
  } do
    group(other, %{"title" => "Romanian learners", "type" => "public"})
    group(other, %{"title" => "Quiet room", "type" => "private"})
    view = page(conn, user)
    render_click(view, "groups_tab", %{"tab" => "browse"})
    assert assigns(view).groups_tab == "browse"

    render_change(view, "browse_groups_filter", %{
      "browse_groups" => %{"title" => " Romanian ", "type" => "public"}
    })

    assert assigns(view).browse_groups_filters == %{"title" => "Romanian", "type" => "public"}
    assert assigns(view).browse_groups_total == 1

    render_click(view, "browse_groups_next", %{})
    render_click(view, "browse_groups_prev", %{})
    render_click(view, "browse_groups_clear", %{})
    assert assigns(view).browse_groups_filters == %{}
    assert assigns(view).browse_groups_total >= 2
  end

  test "a public group is joined and left; leaving one not joined is refused", %{
    conn: conn,
    user: user,
    other: other
  } do
    public = group(other)
    view = page(conn, user)

    render_click(view, "group_join", %{"group_id" => public.id})
    assert member?(public, user)
    assert flash(view, :info)

    render_click(view, "group_leave", %{"group_id" => public.id})
    refute member?(public, user)

    render_click(view, "group_leave", %{"group_id" => public.id})
    assert flash(view, :error)

    render_click(view, "group_join", %{"group_id" => Ecto.UUID.generate()})
    assert flash(view, :error)
  end

  test "a private group's request is cancelled by its sender, or rejected", %{
    conn: conn,
    user: user,
    other: other
  } do
    private = group(other, %{"type" => "private"})
    view = page(conn, user)

    render_click(view, "group_request_join", %{"group_id" => private.id})
    assert [request] = assigns(view).group_pending_requests
    render_click(view, "group_cancel_request", %{"request_id" => request.id})
    assert assigns(view).group_pending_requests == []

    render_click(view, "group_cancel_request", %{"request_id" => Ecto.UUID.generate()})
    assert flash(view, :error)

    {:ok, request} = Groups.request_join(user.id, private.id)
    admin_view = page(conn, other, "&group=#{private.id}")
    render_click(admin_view, "group_reject_request", %{"request_id" => request.id})
    refute member?(private, user)
  end

  test "an admin approves a request from the group's page", %{
    conn: conn,
    user: user,
    other: other
  } do
    private = group(other, %{"type" => "private"})
    {:ok, request} = Groups.request_join(user.id, private.id)

    view = page(conn, other, "&group=#{private.id}")
    assert assigns(view).group_detail.id == private.id
    render_click(view, "group_approve_request", %{"request_id" => request.id})
    assert member?(private, user)

    render_click(view, "group_approve_request", %{"request_id" => request.id})
    assert flash(view, :error)
    render_click(view, "group_reject_request", %{"request_id" => Ecto.UUID.generate()})
    assert flash(view, :error)
  end

  test "an invite found from the search is sent, then accepted", %{
    conn: conn,
    user: user,
    other: other
  } do
    mine = group(other)
    friends!(other, user)
    {:ok, _} = Accounts.update_user_display_name(user, %{"display_name" => "InviteMe"})
    view = page(conn, other, "&group=#{mine.id}")

    render_click(view, "group_invite_search", %{"value" => "  "})
    assert assigns(view).invite_search_results == []

    render_click(view, "group_invite_search", %{"value" => "InviteMe"})
    assert Enum.any?(assigns(view).invite_search_results, &(&1.id == user.id))

    render_click(view, "group_invite_user", %{"group_id" => mine.id, "user_id" => user.id})
    # Still found, now marked Invited: one of the group's pending invites.
    assert Enum.any?(assigns(view).invite_search_results, &(&1.id == user.id))
    assert Enum.any?(assigns(view).group_pending_invites, &(&1.recipient_id == user.id))
    # Inviting again replaces the invite rather than adding a second.
    render_click(view, "group_invite_user", %{"group_id" => mine.id, "user_id" => user.id})
    assert length(Groups.list_invitations(user.id)) == 1

    # Someone who is no friend cannot be invited.
    stranger = AccountsFixtures.user_fixture()
    render_click(view, "group_invite_user", %{"group_id" => mine.id, "user_id" => stranger.id})
    assert flash(view, :error)

    invited = page(conn, user)
    assert [invite] = assigns(invited).group_invitations
    render_click(invited, "group_accept_invite", %{"invite_id" => invite.id})
    assert member?(mine, user)

    render_click(invited, "group_accept_invite", %{"invite_id" => invite.id})
    assert flash(invited, :error)
  end

  # The search's page is ten. Members were filtered out after it, so ten
  # members matching the name left nobody to invite.
  test "the invite search leaves members out of its page, not after it", %{
    conn: conn,
    user: user,
    other: other
  } do
    mine = group(other)
    prefix = "Crew#{System.unique_integer([:positive])}"

    for n <- 1..10 do
      member = AccountsFixtures.user_fixture()
      {:ok, _} = Accounts.update_user_display_name(member, %{"display_name" => "#{prefix}a#{n}"})
      {:ok, _} = Groups.join_group(member.id, mine.id)
    end

    {:ok, _} = Accounts.update_user_display_name(user, %{"display_name" => "#{prefix}z"})
    view = page(conn, other, "&group=#{mine.id}")

    render_click(view, "group_invite_search", %{"value" => prefix})
    assert [%{id: user_id}] = assigns(view).invite_search_results
    assert user_id == user.id

    # A full id finds the player, never a member.
    render_click(view, "group_invite_search", %{"value" => other.id})
    assert assigns(view).invite_search_results == []
    render_click(view, "group_invite_search", %{"value" => user.id})
    assert [%{id: ^user_id}] = assigns(view).invite_search_results
  end

  test "an invite is declined by the invited, or cancelled by its sender", %{
    conn: conn,
    user: user,
    other: other
  } do
    mine = group(other)
    friends!(other, user)
    {:ok, invite} = Groups.invite_to_group(other.id, mine.id, user.id)
    view = page(conn, user)
    render_click(view, "group_decline_invite", %{"invite_id" => invite.id})
    assert assigns(view).group_invitations == []
    render_click(view, "group_decline_invite", %{"invite_id" => invite.id})
    assert flash(view, :error)

    {:ok, invite} = Groups.invite_to_group(other.id, mine.id, user.id)
    sender = page(conn, other)
    assert [_] = assigns(sender).group_sent_invitations
    render_click(sender, "group_cancel_invite", %{"invite_id" => invite.id})
    assert assigns(sender).group_sent_invitations == []
    render_click(sender, "group_cancel_invite", %{"invite_id" => invite.id})
    assert flash(sender, :error)
  end

  test "the admin promotes, demotes and kicks a member, and edits the group", %{
    conn: conn,
    user: user,
    other: other
  } do
    mine = group(other)
    {:ok, _} = Groups.join_group(user.id, mine.id)
    view = page(conn, other, "&group=#{mine.id}")
    assert assigns(view).group_detail.id == mine.id
    assert assigns(view).group_detail_role == "admin"

    render_click(view, "group_promote", %{"group_id" => mine.id, "user_id" => user.id})
    assert Groups.get_membership(mine.id, user.id).role == "admin"
    render_click(view, "group_demote", %{"group_id" => mine.id, "user_id" => user.id})
    assert Groups.get_membership(mine.id, user.id).role == "member"
    render_click(view, "group_members_next", %{})
    render_click(view, "group_members_prev", %{})

    render_click(view, "group_kick", %{"group_id" => mine.id, "user_id" => user.id})
    refute member?(mine, user)
    render_click(view, "group_kick", %{"group_id" => mine.id, "user_id" => user.id})
    assert flash(view, :error)
    render_click(view, "group_promote", %{"group_id" => mine.id, "user_id" => user.id})
    assert flash(view, :error)
    render_click(view, "group_demote", %{"group_id" => mine.id, "user_id" => user.id})
    assert flash(view, :error)

    render_click(view, "group_toggle_edit", %{})
    assert assigns(view).group_editing
    render_change(view, "group_validate_edit", %{"group" => %{"title" => ""}})
    refute assigns(view).group_edit_form.source.valid?
    render_submit(view, "group_save_edit", %{"group" => %{"title" => ""}})
    assert assigns(view).group_edit_form
    render_submit(view, "group_save_edit", %{"group" => %{"title" => "Renamed crew"}})
    assert Groups.get_group(mine.id).title == "Renamed crew"
    assert_redirect(view, "/users/settings?tab=groups")

    view = page(conn, other, "&group=#{mine.id}")
    render_click(view, "group_toggle_edit", %{})
    assert assigns(view).group_edit_form[:icon_url].value == mine.icon_url
    render_submit(view, "group_save_edit", %{"group" => %{"icon_url" => "/icons/moon.svg"}})
    assert Groups.get_group(mine.id).icon_url == "/icons/moon.svg"
    assert_redirect(view, "/users/settings?tab=groups")

    view = page(conn, other, "&group=#{mine.id}")
    render_click(view, "group_close_detail", %{})
    assert assigns(view).group_detail == nil
  end

  test "a member who is not an admin cannot edit the group", %{
    conn: conn,
    user: user,
    other: other
  } do
    mine = group(other)
    {:ok, _} = Groups.join_group(user.id, mine.id)
    view = page(conn, user, "&group=#{mine.id}&edit=1")
    render_submit(view, "group_save_edit", %{"group" => %{"title" => "Mine now"}})
    refute Groups.get_group(mine.id).title == "Mine now"
  end

  test "more requests, invitations and sent invites than a page has are paged", %{
    conn: conn,
    user: user,
    other: other
  } do
    # Each makes fewer groups than one player may.
    owners = [other | for(_ <- 1..2, do: AccountsFixtures.user_fixture())]
    Enum.each(owners, &friends!(user, &1))

    for n <- 1..26, owner = Enum.at(owners, rem(n, 3)) do
      {:ok, _} = Groups.request_join(user.id, group(owner, %{"type" => "private"}).id)
      {:ok, _} = Groups.invite_to_group(owner.id, group(owner, %{"type" => "hidden"}).id, user.id)
    end

    view = page(conn, user)

    for {tab, key} <- [
          {"requests", :shown_pending_requests},
          {"invitations", :group_invitations}
        ] do
      render_click(view, "groups_tab", %{"tab" => tab})
      # The tab's label counts them all, not the page.
      assert has_element?(view, "button[phx-value-tab='#{tab}']", "(26)")
      first = Enum.map(assigns(view)[key], & &1.id)
      assert length(first) == 25

      view
      |> element("button[phx-click='group_list_next'][phx-value-list='#{tab}']")
      |> render_click()

      assert [%{id: last}] = assigns(view)[key]
      refute last in first
    end

    # Declined, the last page is empty: back on the one before it.
    [invite] = assigns(view).group_invitations
    render_click(view, "group_decline_invite", %{"invite_id" => invite.id})
    assert length(assigns(view).group_invitations) == 25
    assert assigns(view).group_lists["invitations"].page == 1
  end

  test "a group's admin pages its join requests", %{conn: conn, user: user} do
    mine = group(user, %{"type" => "private"})

    for _ <- 1..26 do
      {:ok, _} = Groups.request_join(AccountsFixtures.user_fixture().id, mine.id)
    end

    view = page(conn, user, "&group=" <> Groups.full_slug(mine))
    assert length(assigns(view).group_join_requests) == 25

    view
    |> element("button[phx-click='group_list_next'][phx-value-list='join_requests']")
    |> render_click()

    assert [request] = assigns(view).group_join_requests
    render_click(view, "group_reject_request", %{"request_id" => request.id})
    assert length(assigns(view).group_join_requests) == 25
    assert assigns(view).group_lists["join_requests"].count == 25
  end

  test "browsing knows every group the reader is in, not only the page drawn", %{
    conn: conn,
    user: user
  } do
    owners = for _ <- 1..2, do: AccountsFixtures.user_fixture()

    groups =
      for n <- 1..26 do
        title = "deck-#{String.pad_leading("#{n}", 2, "0")}"
        group = group(Enum.at(owners, rem(n, 2)), %{"title" => title, "type" => "public"})
        {:ok, _} = Groups.join_group(user.id, group.id)
        group
      end

    view = page(conn, user)
    assert length(assigns(view).shown_my_groups) == 25
    last = List.last(groups)
    refute has_element?(view, "#my-group-#{last.id}")

    render_click(view, "groups_tab", %{"tab" => "browse"})
    filter = %{"browse_groups" => %{"title" => last.title, "type" => ""}}
    render_change(view, "browse_groups_filter", filter)
    assert has_element?(view, "#browse-group-#{last.id}", "Joined")
    refute has_element?(view, "#browse-group-#{last.id} button[phx-click='group_join']")
  end
end
