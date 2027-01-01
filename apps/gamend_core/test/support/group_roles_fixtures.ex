defmodule Gamend.GroupRolesFixtures do
  @moduledoc """
  A server that declares group roles, for the length of a test.

  They are global (`Gamend.Hooks.Declarations`), so a test that declares some
  runs with `async: false`.
  """

  alias Gamend.Groups.GroupMember
  alias Gamend.Hooks.Declarations
  alias Gamend.Repo

  defmodule Host do
    @moduledoc "A host's hooks module: two roles, and a veto a test can arm."

    def group_roles do
      [
        %{name: "officer", permissions: ~w(edit approve_requests invite kick mute manage_roles)},
        %{
          name: "vice_leader",
          label: "Vice leader",
          permissions: ~w(approve_requests invite)
        }
      ]
    end

    def before_group_role_change(actor_id, target_id, group_id, role) do
      tell({:before_role_change, actor_id, target_id, group_id, role})
      Application.get_env(:gamend_core, :test_role_veto, :ok)
    end

    def after_group_role_changed(actor_id, target_id, group_id, role),
      do: tell({:role_changed, actor_id, target_id, group_id, role})

    defp tell(message) do
      if pid = Application.get_env(:gamend_core, :test_role_listener), do: send(pid, message)
      :ok
    end
  end

  @doc "Declares `officer` above `vice_leader` until the test ends."
  def declare_group_roles(_context \\ %{}) do
    previous = Application.get_env(:gamend_core, :host_hook_modules, [])
    Application.put_env(:gamend_core, :host_hook_modules, [Host])
    Declarations.refresh([])

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:gamend_core, :host_hook_modules, previous)
      Application.delete_env(:gamend_core, :test_role_veto)
      Application.delete_env(:gamend_core, :test_role_listener)
      Declarations.refresh([])
    end)

    :ok
  end

  @doc "Puts a player in a group with a role, past every rule."
  def member_fixture(group_id, user_id, role) do
    Repo.insert!(%GroupMember{group_id: group_id, user_id: user_id, role: role})
  end
end
