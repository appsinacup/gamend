defmodule Gamend.Groups.Roles do
  @moduledoc """
  The roles a group's members can have, highest first.

  `admin` (every permission) and `member` (none) are built in. A host or a
  plugin declares the ones between by exporting `group_roles/0`, highest
  first (`Gamend.Hooks.Declarations`):

      def group_roles do
        [
          %{
            name: "vice_leader",
            label: "Vice leader",
            permissions: ~w(approve_requests invite)
          }
        ]
      end

  They are the same for every group on the server. The permissions are core's,
  `Gamend.Groups.GroupPermission`.

  A role nobody declares any more (its plugin was removed, or failed to load)
  counts as `member`: the row keeps its name and the member loses the rights.

  These functions take role names. What a user may do in a group is
  `Gamend.Groups.can?/3`.
  """

  alias Gamend.Hooks.Declarations

  require Gamend.Groups.GroupPermission, as: GroupPermission
  require Gamend.Groups.GroupRole, as: GroupRole

  @type role :: %{
          name: String.t(),
          label: String.t(),
          rank: non_neg_integer(),
          permissions: [GroupPermission.t()]
        }

  @doc "Every role, highest first: `admin`, the declared ones, `member`."
  @spec all() :: [role()]
  def all do
    declared = Declarations.group_roles()
    top = length(declared) + 1

    between =
      declared
      |> Enum.with_index(1)
      |> Enum.map(fn {role, index} -> Map.put(role, :rank, top - index) end)

    [admin(top) | between] ++ [member()]
  end

  @doc "Whether a host or a plugin declares any role between `admin` and `member`."
  @spec custom?() :: boolean()
  def custom?, do: Declarations.group_roles() != []

  @doc "Every role's name, highest first."
  @spec names() :: [String.t()]
  def names, do: Enum.map(all(), & &1.name)

  @doc "The role a name stands for; `member` for one nobody declares."
  @spec get(String.t() | nil) :: role()
  def get(name), do: Enum.find(all(), member(), &(&1.name == name))

  @doc "Whether a member can be given this role."
  @spec known?(term()) :: boolean()
  def known?(name), do: name in names()

  @doc "Whether a role has a permission."
  @spec can?(String.t() | nil, GroupPermission.t()) :: boolean()
  def can?(name, permission), do: permission in get(name).permissions

  @doc "The names of the roles that have a permission, highest first."
  @spec with_permission(GroupPermission.t()) :: [String.t()]
  def with_permission(permission),
    do: for(role <- all(), permission in role.permissions, do: role.name)

  @doc """
  Whether someone with the role `actor` may act on a member with the role
  `target`: an admin on anyone, anybody else on those ranked below them.
  """
  @spec outranks?(String.t() | nil, String.t() | nil) :: boolean()
  def outranks?(GroupRole.admin(), _target), do: true
  def outranks?(actor, target), do: get(actor).rank > get(target).rank

  @doc "The roles someone with the role `actor` may give, highest first."
  @spec assignable(String.t() | nil) :: [role()]
  def assignable(actor) do
    if can?(actor, GroupPermission.manage_roles()),
      do: Enum.filter(all(), &outranks?(actor, &1.name)),
      else: []
  end

  defp admin(rank) do
    %{
      name: GroupRole.admin(),
      label: "Admin",
      rank: rank,
      permissions: GroupPermission.all()
    }
  end

  defp member, do: %{name: GroupRole.member(), label: "Member", rank: 0, permissions: []}
end
