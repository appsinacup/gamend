defmodule Gamend.Accounts.AvatarHookTest do
  @moduledoc """
  An avatar change passes the `before_user_update` hook on every path, and
  storage ends up holding the picture the row names, nothing else.
  """
  use Gamend.DataCase, async: false
  use Oban.Testing, repo: Gamend.Repo

  import Gamend.AccountsFixtures

  alias Gamend.Accounts
  alias Gamend.Accounts.AvatarMirror
  alias Gamend.Storage

  # What a moderating plugin does: reads the picture, refuses some, keeps the
  # one worn before for others.
  defmodule ModeratingHook do
    alias Gamend.Accounts
    alias Gamend.Storage

    def before_user_update(_user, %{"profile_url" => "/icons/fire.svg" <> _}),
      do: {:error, "No fire here."}

    def before_user_update(user, %{"profile_url" => url} = attrs) do
      case picture(Accounts.avatar_key(user.id, url)) do
        "BAD" -> {:error, "Not that picture."}
        "HOLD" -> {:ok, %{attrs | "profile_url" => user.profile_url}}
        _ -> {:ok, attrs}
      end
    end

    def before_user_update(_user, attrs), do: {:ok, attrs}

    defp picture(nil), do: nil

    defp picture(key) do
      {:ok, bytes} = Storage.get(key)
      bytes
    end
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "avatar_hook_#{System.unique_integer([:positive])}")
    storage = Application.get_env(:gamend_core, Storage.Local)
    hooks = Application.get_env(:gamend_core, :hooks_module)
    Application.put_env(:gamend_core, Storage.Local, dir: dir)
    Application.put_env(:gamend_core, :hooks_module, ModeratingHook)

    on_exit(fn ->
      File.rm_rf(dir)
      restore(Storage.Local, storage)
      restore(:hooks_module, hooks)
    end)

    user = user_fixture()
    worn = put_picture(user, "GOOD")
    {:ok, user} = Accounts.set_uploaded_avatar(user, worn)
    %{user: user, worn: worn}
  end

  defp restore(key, nil), do: Application.delete_env(:gamend_core, key)
  defp restore(key, value), do: Application.put_env(:gamend_core, key, value)

  defp put_picture(user, bytes) do
    key = Storage.build_key("avatars", user.id, "avatar.png")
    {:ok, ^key} = Storage.put(key, bytes, content_type: "image/png")
    key
  end

  defp stored(user),
    do: [prefix: "avatars/#{user.id}/"] |> Storage.list_objects() |> Enum.map(& &1.key)

  test "a picture the hook allows replaces the one before", %{user: user} do
    key = put_picture(user, "FINE")

    assert {:ok, updated} = Accounts.set_uploaded_avatar(user, key)
    assert updated.profile_url == Storage.url(key)
    assert stored(user) == [key]
  end

  test "a refused picture is deleted and the one worn stays", %{user: user, worn: worn} do
    key = put_picture(user, "BAD")

    assert {:error, {:hook_rejected, "Not that picture."}} =
             Accounts.set_uploaded_avatar(user, key)

    assert Accounts.get_user(user.id).profile_url == Storage.url(worn)
    assert stored(user) == [worn]
  end

  # A client may confirm the key it already wears; refusing it now must not
  # delete the picture the account still points at.
  test "refusing the picture already worn does not delete it", %{user: user, worn: worn} do
    {:ok, ^worn} = Storage.put(worn, "BAD", content_type: "image/png")

    assert {:error, {:hook_rejected, _}} = Accounts.set_uploaded_avatar(user, worn)
    assert stored(user) == [worn]
  end

  test "a hook that answers the picture worn before keeps it", %{user: user, worn: worn} do
    key = put_picture(user, "HOLD")

    assert {:ok, updated} = Accounts.set_uploaded_avatar(user, key)
    assert updated.profile_url == Storage.url(worn)
    assert stored(user) == [worn]
  end

  test "a picked icon passes the hook too", %{user: user, worn: worn} do
    assert {:error, {:hook_rejected, "No fire here."}} =
             Accounts.pick_avatar_icon(user, "fire", nil)

    assert stored(user) == [worn]

    assert {:ok, updated} = Accounts.pick_avatar_icon(user, "rocket-launch", nil)
    assert updated.profile_url == "/icons/rocket-launch.svg"
    assert stored(user) == []
  end

  test "a provider's picture the hook refuses is not kept" do
    Application.put_env(:gamend_core, :avatar_mirror_req_options, plug: {Req.Test, __MODULE__})
    on_exit(fn -> Application.delete_env(:gamend_core, :avatar_mirror_req_options) end)

    Req.Test.stub(__MODULE__, fn conn ->
      conn |> Plug.Conn.put_resp_content_type("image/png") |> Plug.Conn.send_resp(200, "BAD")
    end)

    source = "https://cdn.provider.example/a.png"
    {:ok, user} = Accounts.update_user_avatar(user_fixture(), source)

    assert {:cancel, :avatar_not_saved} =
             perform_job(AvatarMirror, %{"user_id" => user.id, "source_url" => source})

    assert Accounts.get_user(user.id).profile_url == source
    assert stored(user) == []
  end

  test "avatar_key/2 names only a picture we store for that user", %{user: user} do
    assert Accounts.avatar_key(user.id, "/storage/avatars/#{user.id}/a.png?x=1") ==
             "avatars/#{user.id}/a.png"

    assert Accounts.avatar_key(user.id, "/storage/avatars/#{Ecto.UUID.generate()}/a.png") == nil
    assert Accounts.avatar_key(user.id, "/icons/fire.svg") == nil
    assert Accounts.avatar_key(user.id, nil) == nil
  end
end
