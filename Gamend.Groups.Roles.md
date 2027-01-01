# `Gamend.Groups.Roles`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/groups/roles.ex#L1)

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

# `role`

```elixir
@type role() :: %{
  name: String.t(),
  label: String.t(),
  rank: non_neg_integer(),
  permissions: [Gamend.Groups.GroupPermission.t()]
}
```

# `all`

```elixir
@spec all() :: [role()]
```

Every role, highest first: `admin`, the declared ones, `member`.

# `assignable`

```elixir
@spec assignable(String.t() | nil) :: [role()]
```

The roles someone with the role `actor` may give, highest first.

# `can?`

```elixir
@spec can?(String.t() | nil, Gamend.Groups.GroupPermission.t()) :: boolean()
```

Whether a role has a permission.

# `custom?`

```elixir
@spec custom?() :: boolean()
```

Whether a host or a plugin declares any role between `admin` and `member`.

# `get`

```elixir
@spec get(String.t() | nil) :: role()
```

The role a name stands for; `member` for one nobody declares.

# `known?`

```elixir
@spec known?(term()) :: boolean()
```

Whether a member can be given this role.

# `names`

```elixir
@spec names() :: [String.t()]
```

Every role's name, highest first.

# `outranks?`

```elixir
@spec outranks?(String.t() | nil, String.t() | nil) :: boolean()
```

Whether someone with the role `actor` may act on a member with the role
`target`: an admin on anyone, anybody else on those ranked below them.

# `with_permission`

```elixir
@spec with_permission(Gamend.Groups.GroupPermission.t()) :: [String.t()]
```

The names of the roles that have a permission, highest first.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
