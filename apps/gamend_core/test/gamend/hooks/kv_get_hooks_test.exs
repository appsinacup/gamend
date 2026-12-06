defmodule Gamend.Hooks.KvGetHooksTest do
  @moduledoc """
  Who decides a KV read: a game module's own `before_kv_get/2` stands in for
  the engine's (`Gamend.Hooks.Default`), so a read it opens past the owner (a
  voyage mate's) is open; a module that writes no rule keeps the engine's,
  every player's rows their own; with no game module the engine's answers.
  """
  use ExUnit.Case, async: false

  alias Gamend.Hooks

  defmodule Wide do
    use Gamend.Hooks

    @impl true
    def before_kv_get("shared", _opts), do: :public
    def before_kv_get(_key, _opts), do: :owner_only
  end

  defmodule Silent do
    use Gamend.Hooks
  end

  setup do
    original = Application.get_env(:gamend_core, :hooks_module)

    on_exit(fn ->
      if original,
        do: Application.put_env(:gamend_core, :hooks_module, original),
        else: Application.delete_env(:gamend_core, :hooks_module)
    end)

    :ok
  end

  test "a game's rule stands in for the engine's: a player's row it opens is open" do
    Application.put_env(:gamend_core, :hooks_module, Wide)

    assert {:ok, :public} == Hooks.internal_call(:before_kv_get, ["shared", %{user_id: "u1"}])
    assert {:ok, :owner_only} == Hooks.internal_call(:before_kv_get, ["saves", %{user_id: "u1"}])
  end

  test "a module that writes no rule keeps every player's rows their own" do
    Application.put_env(:gamend_core, :hooks_module, Silent)

    assert {:ok, :owner_or_lobby_member} ==
             Hooks.internal_call(:before_kv_get, ["saves", %{user_id: "u1"}])

    assert {:ok, :public} == Hooks.internal_call(:before_kv_get, ["welcome", %{}])
  end

  test "with no game module the engine's rule answers" do
    Application.delete_env(:gamend_core, :hooks_module)

    assert {:ok, :owner_or_lobby_member} ==
             Hooks.internal_call(:before_kv_get, ["saves", %{lobby_id: "l1"}])

    assert {:ok, :public} == Hooks.internal_call(:before_kv_get, ["welcome", %{}])
  end
end
