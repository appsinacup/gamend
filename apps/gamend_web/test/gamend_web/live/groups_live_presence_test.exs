defmodule GamendWeb.GroupsLivePresenceTest do
  @moduledoc """
  `/groups/:id` is a public page: who of a group is online shows to its members
  only, as on `GET /api/v1/groups/:id/members`.
  """
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.AccountsFixtures
  alias Gamend.Groups

  setup do
    owner = AccountsFixtures.user_fixture()
    {:ok, group} = Groups.create_group(owner.id, %{"title" => "Seen", "type" => "public"})
    {:ok, _} = Accounts.set_user_online(owner.id)

    %{owner: owner, path: ~p"/groups/#{group.id}"}
  end

  @dot "#group-members-list [role=img][title=Online]"

  test "a member sees who is online", %{conn: conn, owner: owner, path: path} do
    {:ok, view, _html} = conn |> log_in_user(owner) |> live(path)
    assert has_element?(view, @dot)
  end

  test "a visitor and a signed-in stranger see the members and no dot", %{conn: conn, path: path} do
    for conn <- [conn, log_in_user(conn, AccountsFixtures.user_fixture())] do
      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, "#group-members-list tr")
      refute has_element?(view, "#group-members-list [title=Online]")
      refute has_element?(view, "#group-members-list [title=Offline]")
    end
  end
end
