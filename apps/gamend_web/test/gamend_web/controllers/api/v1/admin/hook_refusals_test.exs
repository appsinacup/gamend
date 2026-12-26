defmodule GamendWeb.Api.V1.Admin.HookRefusalsTest do
  @moduledoc """
  A game hook that refuses one of the server's own writes answers 403
  `rejected` with its reason, on every route that makes the write.
  """
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.AccountsFixtures
  alias Gamend.Bans
  alias Gamend.Chat
  alias Gamend.Groups
  alias Gamend.KV
  alias GamendWeb.Auth.Guardian

  defmodule RefuseHook do
    use Gamend.Hooks

    @no {:error, "The game says no."}

    @impl true
    def before_wallet_change(_user_id, _change), do: @no
    @impl true
    def before_inventory_change(_user_id, _change), do: @no
    @impl true
    def before_score_submit(_board, _attrs), do: @no
    @impl true
    def before_kv_put(_key, _entry), do: @no
    @impl true
    def before_kv_delete(_key, _scope), do: @no
    @impl true
    def before_friend_request(_from, _to), do: @no
    @impl true
    def before_ban_create(_attrs), do: @no
    @impl true
    def before_ban_lift(_ban), do: @no
  end

  setup %{conn: conn} do
    admin = AccountsFixtures.user_fixture()
    {:ok, admin} = Gamend.Accounts.update_user(admin, %{is_admin: true})
    player = AccountsFixtures.user_fixture()
    {:ok, entry} = KV.create_entry(%{key: "kept", value: %{"n" => 1}, metadata: %{}})
    {:ok, ban} = Bans.ban(:account, player.id)

    {:ok, board} =
      Gamend.Leaderboards.create_leaderboard(%{
        slug: "refusals",
        title: "Refusals",
        operator: :set,
        sort_order: :desc
      })

    orig = Application.fetch_env(:gamend_core, :hooks_module)
    Application.put_env(:gamend_core, :hooks_module, RefuseHook)

    on_exit(fn ->
      case orig do
        {:ok, mod} -> Application.put_env(:gamend_core, :hooks_module, mod)
        :error -> Application.delete_env(:gamend_core, :hooks_module)
      end
    end)

    {:ok, token, _} = Guardian.encode_and_sign(admin)

    %{
      api: put_req_header(conn, "authorization", "Bearer " <> token),
      page: log_in_user(conn, admin),
      admin: admin,
      player: player,
      entry: entry,
      ban: ban,
      board: board
    }
  end

  defp refused(conn),
    do:
      assert(
        %{"error" => "rejected", "message" => "The game says no."} = json_response(conn, 403)
      )

  test "economy, scores and friend requests", %{api: api, player: player, board: board} do
    coins = %{user_id: player.id, currency: "gold", amount: 1}
    items = %{user_id: player.id, item: "potion", quantity: 1}
    refused(post(api, "/api/v1/admin/economy/grant", coins))
    refused(post(api, "/api/v1/admin/economy/grant_item", items))

    refused(
      post(api, "/api/v1/admin/leaderboards/#{board.id}/records", %{user_id: player.id, score: 1})
    )

    refused(post(api, "/api/v1/friends", %{target_user_id: player.id}))
  end

  test "key-value", %{api: api, entry: entry} do
    refused(put(api, "/api/v1/admin/kv", %{key: "new", value: %{}}))
    refused(delete(api, "/api/v1/admin/kv", %{key: "kept"}))
    refused(post(api, "/api/v1/admin/kv/entries", %{key: "new", data: %{}}))
    refused(patch(api, "/api/v1/admin/kv/entries/#{entry.id}", %{data: %{"n" => 2}}))
    refused(delete(api, "/api/v1/admin/kv/entries/#{entry.id}"))
    assert {:ok, %{value: %{"n" => 1}}} = KV.get("kept")
  end

  test "bans", %{api: api, player: player, ban: ban} do
    refused(post(api, "/api/v1/admin/bans", %{kind: "chat", user_id: player.id}))
    refused(delete(api, "/api/v1/admin/bans/#{ban.id}"))
    assert Bans.banned?(:account, player.id)
    assert {:error, {:hook_rejected, _}} = Bans.lift(:account, player.id)
  end

  test "a group's mute and unmute", %{api: api, admin: admin, player: player} do
    {:ok, group} = Groups.create_group(admin.id, %{"title" => "Mutes", "type" => "public"})
    {:ok, _} = Groups.join_group(player.id, group.id)
    target = %{target_user_id: player.id}

    refused(post(api, "/api/v1/groups/#{group.id}/mute", target))

    # One placed before the game objected.
    Application.delete_env(:gamend_core, :hooks_module)
    {:ok, _} = Chat.mute_user(player.id, "group", group.id)
    Application.put_env(:gamend_core, :hooks_module, RefuseHook)

    refused(post(api, "/api/v1/groups/#{group.id}/unmute", target))
    assert Chat.muted?(player.id, "group", group.id)
  end

  test "an admin page shows the reason and stays up", %{page: conn, entry: entry} do
    {:ok, view, _html} = live(conn, ~p"/admin/kv")
    assert render_click(view, "delete_entry", %{"id" => entry.id}) =~ "The game says no."
    assert KV.get_entry(entry.id)
  end
end
