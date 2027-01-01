# `Gamend.Groups.GroupPermission`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/groups/group_permission.ex#L1)

What a role lets a member do in their group (`Gamend.Groups.Roles`).

- `edit` - change the group: title, type, icon, slowdown
- `invite` - invite players, see and cancel invites, run the invite link
- `approve_requests` - see, approve and reject join requests
- `kick` - remove a member ranked below
- `mute` - mute a member ranked below in the group's chat
- `manage_roles` - give a member ranked below a role ranked below
- `delete` - delete the group

# `t`

```elixir
@type t() :: String.t()
```

# `all`

```elixir
@spec all() :: [t()]
```

Every value.

# `approve_requests`
*macro* 

# `delete`
*macro* 

# `edit`
*macro* 

# `invite`
*macro* 

# `kick`
*macro* 

# `manage_roles`
*macro* 

# `mute`
*macro* 

---

*Consult [api-reference.md](api-reference.md) for complete listing*
