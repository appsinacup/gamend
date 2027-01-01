defmodule Gamend.Hooks.Declarations do
  @moduledoc """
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
  """

  alias Gamend.Groups.GroupPermission
  alias Gamend.Groups.GroupRole
  alias Gamend.Hooks

  require Logger

  @pt_key {__MODULE__, :declarations}
  @empty %{
    notification_types: %{},
    realtime_events: %{},
    realtime_schemas: %{},
    env_vars: [],
    group_roles: []
  }

  @role_name ~r/\A[a-z][a-z0-9_]{0,39}\z/

  @type group_role :: %{name: String.t(), label: String.t(), permissions: [String.t()]}

  @doc "The merged plugin declarations."
  @spec all() :: %{
          notification_types: %{String.t() => String.t()},
          realtime_events: %{String.t() => String.t()},
          realtime_schemas: %{String.t() => module()},
          env_vars: [map()],
          group_roles: [group_role()]
        }
  def all, do: :persistent_term.get(@pt_key, @empty)

  @doc "Notification codes declared by plugins, mapped to their description."
  @spec notification_types() :: %{String.t() => String.t()}
  def notification_types, do: all().notification_types

  @doc "Realtime event names declared by plugins, mapped to their description."
  @spec realtime_events() :: %{String.t() => String.t()}
  def realtime_events, do: all().realtime_events

  @doc "Protobuf modules for realtime events declared by the same plugin."
  @spec realtime_schemas() :: %{String.t() => module()}
  def realtime_schemas, do: all().realtime_schemas

  @doc """
  Env vars declared by plugins, each `%{name:, default:, type:, description:,
  secret:, plugin:}`. `secret` is the plugin's `secret: true`, false otherwise.
  """
  @spec env_vars() :: [map()]
  def env_vars, do: all().env_vars

  @doc "Group roles declared by the host and its plugins, highest first."
  @spec group_roles() :: [group_role()]
  def group_roles, do: all().group_roles

  @doc "Rebuilds the registry from the loaded plugin list."
  @spec refresh([struct()]) :: :ok
  def refresh(plugins) do
    loaded = Enum.filter(plugins, &(&1.status == :ok))

    registry = %{
      notification_types: collect_map(loaded, :notification_types),
      realtime_events: collect_map(loaded, :realtime_events),
      realtime_schemas: collect_realtime_schemas(loaded),
      env_vars: collect_env_vars(loaded),
      group_roles: collect_group_roles(host_modules() ++ loaded)
    }

    :persistent_term.put(@pt_key, registry)
    log(registry)
    :ok
  end

  defp collect_realtime_schemas(plugins) do
    Enum.reduce(plugins, %{}, fn plugin, acc ->
      events = plugin |> call(:realtime_events, %{}) |> normalize_map(plugin, :realtime_events)
      schemas = call(plugin, :realtime_schemas, %{})

      if is_map(schemas) do
        Enum.reduce(schemas, acc, &register_realtime_schema(&1, &2, events, plugin))
      else
        Logger.warning("plugin=#{plugin.name} realtime_schemas must return a map")
        acc
      end
    end)
  end

  defp register_realtime_schema({event, schema}, registered, events, plugin) do
    if Map.has_key?(events, event) and is_atom(schema) and Code.ensure_loaded?(schema) and
         function_exported?(schema, :__message_props__, 0) do
      Map.put_new(registered, event, schema)
    else
      Logger.warning("plugin=#{plugin.name} invalid realtime schema for #{inspect(event)}")
      registered
    end
  end

  # A code declared by two plugins keeps the first (plugins arrive name-sorted),
  # mirroring how KV schema patterns resolve collisions.
  defp collect_map(plugins, callback) do
    Enum.reduce(plugins, %{}, fn plugin, acc ->
      plugin
      |> call(callback, %{})
      |> normalize_map(plugin, callback)
      |> Enum.reduce(acc, fn {code, description}, acc ->
        if Map.has_key?(acc, code) do
          Logger.warning("plugin=#{plugin.name} #{callback}: #{code} already declared; ignored")
          acc
        else
          Map.put(acc, code, description)
        end
      end)
    end)
  end

  defp collect_env_vars(plugins) do
    Enum.flat_map(plugins, fn plugin ->
      plugin
      |> call(:env_vars, [])
      |> List.wrap()
      |> Enum.filter(&valid_env_var?(&1, plugin))
      |> Enum.map(fn var ->
        default = Map.get(var, :default, "")

        %{
          name: var.name,
          default: default,
          type: Map.get(var, :type) || Gamend.Config.infer_type(default),
          description: Map.get(var, :description, ""),
          secret: Map.get(var, :secret) == true,
          plugin: plugin.name
        }
      end)
    end)
  end

  # The host's own hook modules, in the shape of a loaded plugin.
  defp host_modules do
    [Hooks.module() | Application.get_env(:gamend_core, :host_hook_modules, [])]
    |> Enum.uniq()
    |> Enum.map(&%{name: inspect(&1), hooks_module: &1})
  end

  # A name two of them declare keeps the first.
  defp collect_group_roles(modules) do
    modules
    |> Enum.flat_map(fn plugin ->
      plugin |> call(:group_roles, []) |> List.wrap() |> Enum.flat_map(&group_role(&1, plugin))
    end)
    |> Enum.uniq_by(& &1.name)
  end

  defp group_role(%{name: name} = role, plugin) when is_binary(name) do
    permissions = Map.get(role, :permissions, [])

    if Regex.match?(@role_name, name) and name not in GroupRole.all() and is_list(permissions) do
      {known, unknown} = Enum.split_with(permissions, &(&1 in GroupPermission.all()))

      if unknown != [] do
        Logger.warning(
          "plugin=#{plugin.name} group_roles: #{name} has unknown permissions #{inspect(unknown)}; ignored"
        )
      end

      [%{name: name, label: role_label(role), permissions: Enum.uniq(known)}]
    else
      ignore_group_role(role, plugin)
    end
  end

  defp group_role(other, plugin), do: ignore_group_role(other, plugin)

  defp ignore_group_role(role, plugin) do
    Logger.warning(
      "plugin=#{plugin.name} group_roles: ignoring #{inspect(role)} (needs a snake_case :name " <>
        "other than admin and member, and a list of :permissions)"
    )

    []
  end

  defp role_label(%{label: label}) when is_binary(label) and label != "", do: label

  defp role_label(%{name: name}),
    do: name |> String.replace("_", " ") |> String.capitalize()

  defp call(%{hooks_module: nil}, _callback, default), do: default

  defp call(%{hooks_module: mod}, callback, default) do
    if Code.ensure_loaded?(mod) and function_exported?(mod, callback, 0) do
      apply(mod, callback, [])
    else
      default
    end
  rescue
    error ->
      Logger.warning("#{inspect(mod)}.#{callback}/0 raised: #{Exception.message(error)}")
      default
  end

  defp normalize_map(value, plugin, callback) when is_map(value) do
    Enum.reduce(value, %{}, fn
      {code, description}, acc when is_binary(code) and is_binary(description) ->
        Map.put(acc, code, description)

      {code, _bad}, acc when is_binary(code) ->
        Map.put(acc, code, "")

      other, acc ->
        Logger.warning("plugin=#{plugin.name} #{callback}: ignoring #{inspect(other)}")
        acc
    end)
  end

  defp normalize_map(other, plugin, callback) do
    Logger.warning("plugin=#{plugin.name} #{callback} must return a map, got #{inspect(other)}")
    %{}
  end

  defp valid_env_var?(%{name: name}, _plugin) when is_binary(name) and name != "", do: true

  defp valid_env_var?(other, plugin) do
    Logger.warning("plugin=#{plugin.name} env_vars: ignoring #{inspect(other)} (needs :name)")
    false
  end

  defp log(%{notification_types: types, realtime_events: events, env_vars: vars} = registry) do
    roles = Enum.map(registry.group_roles, & &1.name)
    if roles != [], do: Logger.info("group roles: #{inspect(roles)}")
    if types != %{}, do: Logger.info("plugin notification types: #{inspect(Map.keys(types))}")
    if events != %{}, do: Logger.info("plugin realtime events: #{inspect(Map.keys(events))}")
    if vars != [], do: Logger.info("plugin env vars: #{inspect(Enum.map(vars, & &1.name))}")
  end
end
