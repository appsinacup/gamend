defmodule GamendWeb.GroupRoleComponents do
  @moduledoc """
  A group member's role on a page: its badge, and the form that gives them
  another one. The groups pages and Admin → Groups draw the same.
  """
  use GamendWeb, :html

  alias Gamend.Groups.Roles
  alias GamendWeb.GroupLabels

  require Gamend.Groups.GroupRole, as: GroupRole

  attr :role, :string, required: true, doc: "`group_members.role`"

  @doc "A role's name as a badge: admin filled, a declared one outlined, member plain."
  def role_badge(assigns) do
    assigns = assign(assigns, :name, Roles.get(assigns.role).name)

    ~H"""
    <span class={[
      "badge badge-sm whitespace-nowrap",
      case @name do
        GroupRole.admin() -> "badge-info"
        GroupRole.member() -> "badge-ghost"
        _declared -> "badge-outline"
      end
    ]}>
      {GroupLabels.role(@name)}
    </span>
    """
  end

  attr :id, :string, required: true
  attr :member, :map, required: true, doc: "the `Gamend.Groups.GroupMember`"
  attr :roles, :list, required: true, doc: "those the reader may give (`Roles.assignable/1`)"
  attr :on_save, :string, required: true, doc: "the event, with `group_id`, `user_id` and `role`"

  @doc "A select of the roles the reader may give a member, kept by Save."
  def role_form(assigns) do
    ~H"""
    <.form for={%{}} id={@id} phx-submit={@on_save} class="flex items-center gap-1">
      <input type="hidden" name="group_id" value={@member.group_id} />
      <input type="hidden" name="user_id" value={@member.user_id} />
      <select
        id={"#{@id}-role"}
        name="role"
        aria-label={gettext("Role")}
        class="select select-xs w-36"
      >
        {Phoenix.HTML.Form.options_for_select(
          for(role <- @roles, do: {GroupLabels.role(role.name), role.name}),
          Roles.get(@member.role).name
        )}
      </select>
      <button type="submit" class="btn btn-xs btn-outline btn-primary">
        <.icon name="hero-check-solid" class="size-4" />
        {gettext("Save")}
      </button>
    </.form>
    """
  end
end
