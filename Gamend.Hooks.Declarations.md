# `Gamend.Hooks.Declarations`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/hooks/declarations.ex#L1)

Registry of what a plugin *declares* it contributes, for observability and
validation.

Optional callbacks, registered the same convention-based way as
`Gamend.Hooks.KvSchemas` — export them from the plugin's hooks module and
they are picked up at load:

    def notification_types do
      %{"rival_online" => "A rival the player follows came online"}
    end

    def realtime_events do
      %{"quest_progress" => "Objective counter moved"}
    end

    def realtime_schemas do
      %{"quest_progress" => MyGame.QuestProgress}
    end

    def env_vars do
      [%{name: "MYGAME_DIFFICULTY", default: "normal", description: "Global difficulty"}]
    end

    def group_roles do
      [%{name: "vice_leader", label: "Vice leader", permissions: ~w(approve_requests invite)}]
    end

`notification_types/0` is **enforced**: `Gamend.Notifications` rejects a
notification whose `metadata["type"]` is not declared by core or a plugin, so
a client is never sent a code nobody documented. The other two are
declarations only — a plugin can always read an env var directly, and events
are validated at the push site — but they make the admin runtime page tell
the whole truth instead of only core's half.

`group_roles/0` is enforced too: the roles between `admin` and `member` a
group's members can have, highest first (`Gamend.Groups.Roles`). A host app
may declare them as well, from `:hooks_module` or a module of
`:host_hook_modules`; its roles rank above a plugin's.

# `group_role`

```elixir
@type group_role() :: %{
  name: String.t(),
  label: String.t(),
  permissions: [String.t()]
}
```

# `all`

```elixir
@spec all() :: %{
  notification_types: %{required(String.t()) =&gt; String.t()},
  realtime_events: %{required(String.t()) =&gt; String.t()},
  realtime_schemas: %{required(String.t()) =&gt; module()},
  env_vars: [map()],
  group_roles: [group_role()]
}
```

The merged plugin declarations.

# `env_vars`

```elixir
@spec env_vars() :: [map()]
```

Env vars declared by plugins, each `%{name:, default:, type:, description:,
secret:, plugin:}`. `secret` is the plugin's `secret: true`, false otherwise.

# `group_roles`

```elixir
@spec group_roles() :: [group_role()]
```

Group roles declared by the host and its plugins, highest first.

# `notification_types`

```elixir
@spec notification_types() :: %{required(String.t()) =&gt; String.t()}
```

Notification codes declared by plugins, mapped to their description.

# `realtime_events`

```elixir
@spec realtime_events() :: %{required(String.t()) =&gt; String.t()}
```

Realtime event names declared by plugins, mapped to their description.

# `realtime_schemas`

```elixir
@spec realtime_schemas() :: %{required(String.t()) =&gt; module()}
```

Protobuf modules for realtime events declared by the same plugin.

# `refresh`

```elixir
@spec refresh([struct()]) :: :ok
```

Rebuilds the registry from the loaded plugin list.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
