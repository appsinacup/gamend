defmodule GamendWeb.UserLive.Settings.GroupsTab do
  @moduledoc """
  Groups tab of the user settings page: my groups, browsing/joining,
  invitations, join requests, and per-group management (members, roles,
  editing, notifications).

  Also a page of its own, `GamendWeb.UserLive.Groups`, which sets
  `groups_path` to its URL. It follows the host's groups settings: only the
  types it allows are offered (`Gamend.Groups.types/0`), a host with no
  listed type has no Find or request tabs, and a member who may invite shares
  the group's invite link (`Gamend.Groups.InviteLinks`). What a member is
  offered is what their role may do (`Gamend.Groups.Roles`). A host that fixes every group's
  member cap (`Gamend.Groups.fixed_max_members/0`) is not asked it. A new
  group starts from a random title and icon (`Gamend.Groups.change_new_group/0`),
  and its admins pick one of the site's icons as its `icon_url` (`Gamend.Icons`).

  A group opens by its row, and its URL names it by its slug
  (`Gamend.Groups.full_slug/1`): on the page of its own a path under it,
  `/users/groups/<owner>/<slug>`, and `?group=<owner>/<slug>` on the settings
  page; its page is where it is left.
  """

  use GamendWeb, :html
  use GamendWeb.LiveEvents
  import GamendWeb.GroupRoleComponents
  import Phoenix.LiveView

  alias Gamend.Friends
  alias Gamend.Groups
  alias Gamend.Groups.Group
  alias Gamend.Groups.Roles
  alias GamendWeb.GroupIconUpload
  alias GamendWeb.GroupLabels
  alias GamendWeb.GroupLinks
  alias GamendWeb.LiveHelpers
  alias GamendWeb.UserLive.Settings.Shared

  require GamendWeb.UserLive.Settings.SettingsTab, as: SettingsTab
  require Gamend.Groups.JoinRequestStatus, as: JoinRequestStatus
  require GamendWeb.UserLive.Settings.GroupsListTab, as: GroupsListTab
  require GamendWeb.UserLive.Settings.GroupsPagedList, as: PagedList
  require Gamend.Groups.GroupPermission, as: GroupPermission
  require Gamend.Groups.GroupRole, as: GroupRole
  require Gamend.Groups.GroupType, as: GroupType

  @events ~w(groups_tab groups_toggle_create group_random_name group_validate_create group_create
             group_leave group_join group_request_join group_accept_invite
             group_decline_invite group_cancel_request group_cancel_invite
             group_approve_request group_reject_request browse_groups_filter
             browse_groups_clear browse_groups_prev browse_groups_next
             group_close_detail group_toggle_edit
             group_validate_edit group_save_edit group_kick group_promote
             group_demote group_set_role group_members_prev group_members_next group_invite_search
             group_list_prev group_list_next group_invite_user group_link_create group_link_delete group_icon_cancel)

  # The lists `group_list_prev` and `group_list_next` page, each on its own.
  @group_lists PagedList.all()
  @list_page_size 25

  @reloads [
    :group_created,
    :group_invite_accepted,
    :group_invite_declined,
    :group_invite_cancelled,
    :group_join_request_approved,
    :group_join_request_rejected,
    :member_joined,
    :member_left,
    :member_kicked,
    :member_promoted,
    :member_demoted,
    :join_request_approved,
    :join_request_rejected
  ]

  @doc "The events `handle_event/3` takes, for the page the tab is on to route."
  @spec events() :: [String.t()]
  def events, do: @events

  @doc "The `{event, payload}` messages after which the page reloads the tab (`reload_groups/1`)."
  @spec reloads() :: [atom()]
  def reloads, do: @reloads

  def assign_defaults(socket) do
    types = Groups.types()

    socket
    |> assign(:groups_path, nil)
    |> assign(:group_types, types)
    |> GroupIconUpload.allow(Shared.current_user(socket))
    |> assign(:group_fixed_max, Groups.fixed_max_members())
    |> assign(:group_owner, owner_name(socket))
    |> assign(:create_slug_auto, "")
    # Public and private groups are listed (`Groups.list_groups/2`); a host
    # that allows neither, or closes the listing, has nothing to find.
    |> assign(
      :groups_browse?,
      Enum.any?(types, &(&1 in [GroupType.public(), GroupType.private()])) and
        GamendWeb.Features.enabled?(:list_groups)
    )
    |> assign(:group_requests?, GroupType.private() in types)
    |> assign(:group_invite_anyone?, Groups.invite_anyone?())
    |> assign(:group_links?, Groups.invite_links?())
    |> assign(:group_invite_link, nil)
    |> assign(:group_invite_link_url, nil)
    |> assign(:group_pending_invites, [])
    |> assign(:shown_pending_invites, [])
    |> assign(:group_lists, Map.new(@group_lists, &{&1, %{page: 1, count: 0, total_pages: 0}}))
    |> assign(:groups_tab, GroupsListTab.my_groups())
    |> assign(:groups_tab_picked?, false)
    |> assign(:my_groups, [])
    |> assign(:shown_my_groups, [])
    |> assign(:groups_count, 0)
    |> assign(:group_invitations, [])
    |> assign(:group_pending_requests, [])
    |> assign(:shown_pending_requests, [])
    |> assign(:group_sent_invitations, [])
    |> stream(:browse_groups, [], dom_id: &"browse-group-#{&1.id}")
    |> assign(:browse_groups_page, 1)
    |> assign(:browse_groups_page_size, 25)
    |> assign(:browse_groups_total, 0)
    |> assign(:browse_groups_total_pages, 0)
    |> assign(:browse_groups_filters, %{})
    |> assign(:browse_groups_form, to_form(%{"title" => "", "type" => ""}, as: :browse_groups))
    |> assign(:groups_show_create, false)
    |> assign(:create_group_form, to_form(Groups.change_group(%Group{}), as: :group))
    |> assign(:group_detail, nil)
    |> assign(:group_detail_ref, nil)
    |> assign(:group_detail_owner, nil)
    |> assign(:group_detail_role, nil)
    |> assign(:group_can, [])
    |> assign(:group_members, [])
    |> assign(:group_members_page, 1)
    |> assign(:group_members_page_size, 25)
    |> assign(:group_members_total, 0)
    |> assign(:group_members_total_pages, 0)
    |> assign(:invite_search_query, "")
    |> assign(:invite_search_results, [])
    |> assign(:invite_friends, [])
    |> assign(:group_editing, false)
    |> assign(:group_edit_form, nil)
    |> assign(:group_join_requests, [])
    |> assign(:group_invite_link, nil)
    |> assign(:group_invite_link_url, nil)
    |> assign(:group_pending_invites, [])
  end

  def tab(assigns) do
    ~H"""
    <div :if={@settings_tab == SettingsTab.groups()}>
      <%!-- Groups section --%>
      <div class="card bg-base-200 p-4 rounded-lg mt-6">
        <div class="flex items-center justify-between">
          <%!-- On a page of its own the page's title says it. --%>
          <div :if={is_nil(@groups_path)}>
            <div class="font-semibold text-lg">{gettext("Groups")}</div>
          </div>
          <div class="ms-auto flex gap-2">
            <%!-- On a page of its own the title row has Back. --%>
            <%= if @group_detail && is_nil(@groups_path) do %>
              <button phx-click="group_close_detail" data-leaves-form class="btn btn-sm btn-ghost">
                <.icon name="hero-arrow-left-solid" class="size-4 rtl:-scale-x-100" />
                {gettext("Back")}
              </button>
            <% end %>
            <%!-- Only the list makes a group. --%>
            <button
              :if={is_nil(@group_detail) or @groups_show_create}
              id="groups-toggle-create"
              phx-click="groups_toggle_create"
              class={[
                "btn btn-sm",
                if(@groups_show_create, do: "btn-ghost", else: "btn-primary")
              ]}
            >
              <%= if @groups_show_create do %>
                <.icon name="hero-x-mark-solid" class="size-4" />
                {gettext("Cancel")}
              <% else %>
                <.icon name="hero-plus-solid" class="size-4" />
                {gettext("Create")}
              <% end %>
            </button>
            <%!-- Up here where the form's length cannot hide it. --%>
            <button
              :if={@groups_show_create}
              id="group-create-submit"
              type="submit"
              form="create-group-form"
              class="btn btn-sm btn-primary"
            >
              <.icon name="hero-plus-solid" class="size-4" />
              {gettext("Create")}
            </button>
            <%= if @group_editing && GroupPermission.edit() in @group_can && !@groups_show_create do %>
              <button
                id="group-edit-cancel"
                type="button"
                phx-click="group_toggle_edit"
                class="btn btn-sm btn-ghost"
              >
                <.icon name="hero-x-mark-solid" class="size-4" />
                {gettext("Cancel")}
              </button>
              <button
                id="group-edit-save"
                type="submit"
                form="group-edit-form"
                class="btn btn-sm btn-primary"
              >
                <.icon name="hero-check-solid" class="size-4" />
                {gettext("Save")}
              </button>
            <% end %>
          </div>
        </div>

        <%!-- Create group form --%>
        <%= if @groups_show_create do %>
          <div class="mt-4 border border-base-300 rounded-lg p-4 bg-base-100">
            <div class="font-semibold text-sm mb-3">{gettext("Create")}</div>
            <.form
              for={@create_group_form}
              id="create-group-form"
              phx-change="group_validate_create"
              phx-submit="group_create"
            >
              <div class="grid grid-cols-1 md:grid-cols-2 gap-3">
                <div>
                  <.input
                    field={@create_group_form[:title]}
                    type="text"
                    label={gettext("Title")}
                    phx-debounce="300"
                    required
                  />
                  <div class="mt-1 flex justify-end">
                    <button
                      id="create-group-random-name"
                      type="button"
                      phx-click="group_random_name"
                      class="btn btn-ghost btn-xs"
                    >
                      <.icon name="hero-sparkles-solid" class="size-3.5" />
                      {gettext("Another name")}
                    </button>
                  </div>
                </div>
                <.slug_input field={@create_group_form[:slug]} owner={@group_owner} />
                <.input
                  field={@create_group_form[:description]}
                  type="text"
                  label={gettext("Description")}
                />
                <div :if={length(@group_types) > 1}>
                  <.input
                    field={@create_group_form[:type]}
                    type="select"
                    label={gettext("Type")}
                    options={GroupLabels.type_options(@group_types)}
                  />
                  <p class="mt-1 text-xs text-muted">
                    {GroupLabels.types_hint(@group_types)}
                  </p>
                </div>
                <.input
                  :if={is_nil(@group_fixed_max)}
                  field={@create_group_form[:max_members]}
                  type="number"
                  label={gettext("Max members")}
                />
                <div class="md:col-span-2">
                  <GroupIconUpload.field
                    id="create-group-icon"
                    field={@create_group_form[:icon_url]}
                    uploads={@group_icon_upload? && @uploads}
                  />
                </div>
              </div>
            </.form>
          </div>
        <% end %>

        <%!-- Group Detail View --%>
        <%= if @group_detail && !@groups_show_create do %>
          <div class="mt-4">
            <%!-- Edit form (`edit`) --%>
            <%= if @group_editing && GroupPermission.edit() in @group_can do %>
              <.form
                for={@group_edit_form}
                id="group-edit-form"
                phx-change="group_validate_edit"
                phx-submit="group_save_edit"
                data-unsaved={unsaved?(@group_edit_form, @group_icon_upload? && @uploads.group_icon)}
                class="space-y-3"
              >
                <.input field={@group_edit_form[:title]} label={gettext("Name")} type="text" />
                <.slug_input field={@group_edit_form[:slug]} owner={@group_detail_owner} />
                <.input
                  field={@group_edit_form[:description]}
                  label={gettext("Description")}
                  type="textarea"
                />
                <.input
                  :if={length(@group_types) > 1}
                  field={@group_edit_form[:type]}
                  label={gettext("Type")}
                  type="select"
                  options={GroupLabels.type_options(@group_types, @group_detail.type)}
                />
                <.input
                  :if={is_nil(@group_fixed_max)}
                  field={@group_edit_form[:max_members]}
                  label={gettext("Max members")}
                  type="number"
                />
                <GroupIconUpload.field
                  id="edit-group-icon"
                  field={@group_edit_form[:icon_url]}
                  uploads={@group_icon_upload? && @uploads}
                />
              </.form>
            <% else %>
              <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div class="space-y-2 text-sm">
                  <div class="flex items-center gap-2">
                    <strong>{gettext("Name")}:</strong>
                    <.entity_icon
                      icon_url={@group_detail.icon_url}
                      type={:group}
                      class="size-5 shrink-0 text-muted"
                    />
                    {@group_detail.title}
                  </div>
                  <div>
                    <strong>{gettext("Slug")}:</strong>
                    <span class="font-mono">{@group_detail_ref}</span>
                  </div>
                  <div>
                    <strong>{gettext("Description")}:</strong> {@group_detail.description ||
                      "-"}
                  </div>
                  <div :if={length(@group_types) > 1}>
                    <strong>{gettext("Type")}:</strong>
                    <span class={[
                      "badge badge-sm",
                      cond do
                        @group_detail.type == GroupType.public() -> "badge-success"
                        @group_detail.type == GroupType.private() -> "badge-warning"
                        true -> "badge-error"
                      end
                    ]}>
                      {GroupLabels.type(@group_detail.type)}
                    </span>
                  </div>
                  <div>
                    <strong>{gettext("Max members")}:</strong> {@group_detail.max_members}
                  </div>
                  <div>
                    <strong>{gettext("Date")}:</strong> <.timestamp at={@group_detail.inserted_at} />
                  </div>
                </div>
                <div class="space-y-2 text-sm">
                  <div>
                    <strong>{gettext("Role")}:</strong>
                    <.role_badge role={@group_detail_role} />
                  </div>
                  <div class="flex gap-2">
                    <button
                      :if={GroupPermission.edit() in @group_can}
                      phx-click="group_toggle_edit"
                      class="btn btn-sm btn-outline btn-info"
                    >
                      <.icon name="hero-pencil-solid" class="size-4" />
                      {gettext("Edit")}
                    </button>
                    <button
                      phx-click="group_leave"
                      phx-value-group_id={@group_detail.id}
                      class="btn btn-sm btn-outline btn-error"
                      data-confirm
                    >
                      <.icon name="hero-x-mark-solid" class="size-4" />
                      {gettext("Leave")}
                    </button>
                  </div>
                </div>
              </div>
            <% end %>

            <%!-- Members list --%>
            <div class="mt-4">
              <div class="font-semibold text-sm">{gettext("Members")} ({@group_members_total})</div>
              <div class="overflow-x-auto mt-2">
                <table id="group-members-table" class="table table-zebra w-full">
                  <thead>
                    <tr>
                      <th></th>
                      <th>{gettext("Name")}</th>
                      <th>{gettext("Role")}</th>
                      <th>{gettext("Joined")}</th>
                      <%= if manages_members?(@group_can) do %>
                        <th>{gettext("Actions")}</th>
                      <% end %>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={m <- @group_members}
                      id={"gm-" <> to_string(m.id)}
                    >
                      <td>
                        <span
                          class={[
                            "inline-block w-2 h-2 rounded-full",
                            if(m.user.is_online, do: "bg-green-500", else: "bg-gray-400")
                          ]}
                          title={
                            if(m.user.is_online, do: gettext("Online"), else: gettext("Offline"))
                          }
                        />
                      </td>
                      <td class="text-sm">
                        <.player_card
                          user={m.user}
                          name={LiveHelpers.public_user_name(m.user)}
                          size="sm"
                          you={m.user_id == @user.id}
                          class="max-w-[16rem]"
                        />
                      </td>
                      <td>
                        <.role_badge role={m.role} />
                      </td>
                      <td class="text-sm whitespace-nowrap">
                        <.timestamp at={m.inserted_at} />
                      </td>
                      <%= if manages_members?(@group_can) do %>
                        <td>
                          <div :if={m.user_id != @user.id} class="flex items-center gap-1">
                            <%= cond do %>
                              <% not acts_on?(@group_detail_role, GroupPermission.manage_roles(), m) -> %>
                              <% Roles.custom?() -> %>
                                <.role_form
                                  id={"group-role-#{m.user_id}"}
                                  member={m}
                                  roles={Roles.assignable(@group_detail_role)}
                                  on_save="group_set_role"
                                />
                              <% m.role == GroupRole.admin() -> %>
                                <button
                                  phx-click="group_demote"
                                  phx-value-group_id={@group_detail.id}
                                  phx-value-user_id={m.user_id}
                                  class="btn btn-xs btn-outline btn-warning"
                                >
                                  <.icon name="hero-arrow-down-solid" class="size-4" />
                                  {gettext("Demote")}
                                </button>
                              <% true -> %>
                                <button
                                  phx-click="group_promote"
                                  phx-value-group_id={@group_detail.id}
                                  phx-value-user_id={m.user_id}
                                  class="btn btn-xs btn-outline btn-primary"
                                >
                                  <.icon name="hero-arrow-up-solid" class="size-4" />
                                  {gettext("Promote")}
                                </button>
                            <% end %>
                            <button
                              :if={acts_on?(@group_detail_role, GroupPermission.kick(), m)}
                              phx-click="group_kick"
                              phx-value-group_id={@group_detail.id}
                              phx-value-user_id={m.user_id}
                              class="btn btn-xs btn-outline btn-error"
                              data-confirm
                            >
                              <.icon name="hero-user-minus-solid" class="size-4" />
                              {gettext("Kick")}
                            </button>
                          </div>
                        </td>
                      <% end %>
                    </tr>
                  </tbody>
                </table>
              </div>

              <div :if={@group_members_total_pages > 1} class="mt-2">
                <.pagination
                  page={@group_members_page}
                  total_pages={@group_members_total_pages}
                  total_count={@group_members_total}
                  on_prev="group_members_prev"
                  on_next="group_members_next"
                />
              </div>
            </div>

            <%!-- Incoming Join Requests (`approve_requests`) --%>
            <div
              :if={GroupPermission.approve_requests() in @group_can && @group_join_requests != []}
              class="mt-6"
            >
              <h4 class="font-semibold text-base mb-3">
                {gettext("Join requests")} ({@group_lists[PagedList.join_requests()].count})
              </h4>
              <div class="space-y-2">
                <div
                  :for={req <- @group_join_requests}
                  class="flex items-center justify-between p-2 rounded-lg bg-base-200/60"
                >
                  <div class="flex items-center gap-2">
                    <div class="text-sm font-medium">
                      <.player_card
                        user={req.user}
                        name={LiveHelpers.public_user_name(req.user)}
                        subtitle={nil}
                        size="sm"
                      />
                    </div>
                    <span class="text-xs text-muted">
                      {LiveHelpers.public_user_handle(req.user)} &mdash;
                      <.timestamp at={req.inserted_at} />
                    </span>
                  </div>
                  <div class="flex gap-1">
                    <button
                      phx-click="group_approve_request"
                      phx-value-request_id={req.id}
                      class="btn btn-sm btn-primary"
                    >
                      <.icon name="hero-check-solid" class="size-4" />
                      {gettext("Approve")}
                    </button>
                    <button
                      phx-click="group_reject_request"
                      phx-value-request_id={req.id}
                      class="btn btn-sm btn-outline btn-error"
                    >
                      <.icon name="hero-x-mark-solid" class="size-4" />
                      {gettext("Reject")}
                    </button>
                  </div>
                </div>
              </div>
              <.list_pager list={PagedList.join_requests()} pages={@group_lists} />
            </div>

            <%!-- Invite Members (`invite`) --%>
            <div :if={GroupPermission.invite() in @group_can} class="mt-6">
              <h4 class="font-semibold text-base mb-3">{gettext("Invite")}</h4>

              <%!-- Invite link: anyone signed in who opens it joins --%>
              <div
                :if={@group_links?}
                id="group-invite-link"
                class="mb-5 rounded-box border border-base-300 p-3"
              >
                <div class="text-sm font-medium">{gettext("Invite link")}</div>
                <%= if @group_invite_link do %>
                  <div class="mt-2 flex gap-2">
                    <input
                      id="group-invite-link-url"
                      type="text"
                      readonly
                      value={@group_invite_link_url}
                      class="input input-bordered input-sm w-full font-mono"
                    />
                    <button
                      type="button"
                      id="group-invite-link-copy"
                      phx-hook="CopyText"
                      data-target="group-invite-link-url"
                      data-copied={gettext("Copied")}
                      class="btn btn-sm btn-primary"
                    >
                      <.icon name="hero-clipboard-document-solid" class="size-4" />
                      {gettext("Copy")}
                    </button>
                  </div>
                  <p class="mt-2 text-xs text-muted">
                    {gettext("Anyone signed in who opens it joins as a member.")}
                    {gettext("Expires")}
                    <.timestamp at={@group_invite_link.expires_at} />. {gettext(
                      "Joined through it: %{count}.",
                      count: @group_invite_link.uses
                    )}
                  </p>
                  <div class="mt-2 flex gap-2">
                    <button
                      type="button"
                      id="group-invite-link-new"
                      phx-click="group_link_create"
                      data-confirm
                      class="btn btn-ghost btn-xs"
                    >
                      <.icon name="hero-plus-solid" class="size-4" />
                      {gettext("New link")}
                    </button>
                    <button
                      type="button"
                      id="group-invite-link-off"
                      phx-click="group_link_delete"
                      class="btn btn-ghost btn-xs text-error"
                    >
                      <.icon name="hero-power-solid" class="size-4" />
                      {gettext("Turn off")}
                    </button>
                  </div>
                <% else %>
                  <p class="mt-1 text-xs text-muted">
                    {gettext(
                      "Share a link: anyone signed in who opens it joins as a member, until it expires."
                    )}
                  </p>
                  <button
                    type="button"
                    id="group-invite-link-create"
                    phx-click="group_link_create"
                    class="btn btn-sm mt-2"
                  >
                    <.icon name="hero-plus-solid" class="size-4" />
                    {gettext("Create link")}
                  </button>
                <% end %>
              </div>

              <%!-- Search by name or user ID --%>
              <div class="form-control mb-3">
                <label class="label">
                  <span class="label-text">{gettext("Search...")}</span>
                </label>
                <input
                  id="invite-search-input"
                  type="text"
                  phx-keyup="group_invite_search"
                  phx-debounce="300"
                  value={@invite_search_query}
                  placeholder={gettext("Search...")}
                  class="input input-bordered input-sm w-full max-w-xs"
                  autocomplete="off"
                />
              </div>

              <%!-- Search results --%>
              <div :if={@invite_search_results != []} class="mb-4">
                <div class="text-xs font-medium text-muted mb-1">
                  {gettext("Name")}
                </div>
                <div class="space-y-1 max-h-48 overflow-y-auto">
                  <div
                    :for={u <- @invite_search_results}
                    class="flex items-center justify-between p-2 rounded-lg bg-base-200/60"
                  >
                    <div class="flex items-center gap-2">
                      <.player_avatar user={u} class="size-6 shrink-0" />
                      <div>
                        <span class="text-sm font-medium"><.player_name name={
                          LiveHelpers.public_user_name(u)
                        } /></span>
                        <span class="text-xs text-muted ms-1">
                          {LiveHelpers.public_user_handle(u)}
                        </span>
                      </div>
                    </div>
                    <span
                      :if={invited?(@group_pending_invites, u.id)}
                      class="badge badge-sm badge-ghost"
                    >
                      {gettext("Invited")}
                    </span>
                    <button
                      :if={
                        u.id != @current_scope.user_id and
                          not invited?(@group_pending_invites, u.id)
                      }
                      phx-click="group_invite_user"
                      phx-value-group_id={@group_detail.id}
                      phx-value-user_id={u.id}
                      class="btn btn-sm btn-primary"
                    >
                      <.icon name="hero-paper-airplane-solid" class="size-4" />
                      {gettext("Invite")}
                    </button>
                  </div>
                </div>
              </div>

              <div
                :if={@invite_search_query != "" && @invite_search_results == []}
                class="mb-4 text-sm text-muted"
              >
                {gettext("No results.")}
              </div>

              <%!-- Quick invite from friends --%>
              <div :if={@invite_friends != []} class="mt-3">
                <div class="text-xs font-medium text-muted mb-1">
                  {gettext("Friends")}
                </div>
                <div class="space-y-1 max-h-48 overflow-y-auto">
                  <div
                    :for={f <- @invite_friends}
                    class="flex items-center justify-between p-2 rounded-lg bg-base-200/40"
                  >
                    <div class="flex items-center gap-2">
                      <div class={[
                        "w-2 h-2 rounded-full",
                        if(Map.get(f, :is_online, false),
                          do: "bg-success",
                          else: "bg-base-content/30"
                        )
                      ]} />
                      <.player_avatar user={f} class="size-6 shrink-0" />
                      <span class="text-sm"><.player_name name={LiveHelpers.public_user_name(f)} /></span>
                    </div>
                    <span
                      :if={invited?(@group_pending_invites, f.id)}
                      class="badge badge-sm badge-ghost"
                    >
                      {gettext("Invited")}
                    </span>
                    <button
                      :if={not invited?(@group_pending_invites, f.id)}
                      phx-click="group_invite_user"
                      phx-value-group_id={@group_detail.id}
                      phx-value-user_id={f.id}
                      class="btn btn-sm btn-outline btn-primary"
                    >
                      <.icon name="hero-paper-airplane-solid" class="size-4" />
                      {gettext("Invite")}
                    </button>
                  </div>
                </div>
              </div>

              <div
                :if={@invite_friends == [] && !@group_invite_anyone?}
                class="mt-3 text-sm text-muted"
              >
                {gettext("No results.")}
              </div>

              <%!-- The group's pending invitations, whoever sent them --%>
              <div :if={@group_pending_invites != []} id="group-pending-invites" class="mt-5">
                <div class="text-xs font-medium text-muted mb-1">
                  {gettext("Pending invites")} ({@group_lists[PagedList.pending_invites()].count})
                </div>
                <div class="space-y-1">
                  <div
                    :for={inv <- @shown_pending_invites}
                    id={"group-pending-invite-#{inv.id}"}
                    class="flex items-center justify-between gap-2 p-2 rounded-lg bg-base-200/40"
                  >
                    <div class="flex min-w-0 items-center gap-2 text-sm">
                      <.player_avatar user={invite_user(inv, :recipient)} class="size-6 shrink-0" />
                      <.player_name name={inv.recipient_name} />
                      <span class="text-xs text-muted ms-1">
                        {gettext("by %{name}", name: inv.sender_name)} ·
                        <.timestamp at={inv.inserted_at} />
                      </span>
                    </div>
                    <button
                      phx-click="group_cancel_invite"
                      phx-value-invite_id={inv.id}
                      class="btn btn-xs btn-ghost text-error"
                    >
                      <.icon name="hero-x-mark-solid" class="size-4" />
                      {gettext("Cancel")}
                    </button>
                  </div>
                </div>
                <.list_pager list={PagedList.pending_invites()} pages={@group_lists} />
              </div>
            </div>
          </div>
        <% end %>

        <%!-- Tabs (hidden when viewing detail) --%>
        <%= if !@group_detail && !@groups_show_create do %>
          <%!-- Sub-tabs --%>
          <div class="mt-4 border-b border-base-300 pb-2 overflow-x-auto">
            <div class="flex gap-2 min-w-max">
              <button
                :for={{tab, label} <- sub_tabs(assigns)}
                phx-click="groups_tab"
                phx-value-tab={tab}
                class={[
                  "btn btn-sm flex-none",
                  if(@groups_tab == tab, do: "btn-primary", else: "btn-ghost")
                ]}
              >
                {label}
              </button>
            </div>
          </div>

          <%!-- My Groups tab --%>
          <%= if @groups_tab == GroupsListTab.my_groups() do %>
            <%= if @groups_count == 0 do %>
              <div class="mt-4 text-sm text-muted">
                {gettext("No results.")}
              </div>
            <% else %>
              <div class="overflow-x-auto mt-4">
                <table id="my-groups-table" class="table table-zebra w-full">
                  <thead>
                    <tr>
                      <th>{gettext("Title")}</th>
                      <th :if={length(@group_types) > 1}>{gettext("Type")}</th>
                      <th :if={is_nil(@group_fixed_max)}>{gettext("Max members")}</th>
                      <th>{gettext("Role")}</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={{group, role} <- @shown_my_groups}
                      id={"my-group-" <> to_string(group.id)}
                      class={clickable_row()}
                    >
                      <td class="text-sm">
                        <div class="flex items-center gap-3">
                          <.entity_icon
                            icon_url={group.icon_url}
                            type={:group}
                            class="size-6 shrink-0 text-muted"
                          />
                          <div class="min-w-0">
                            <.row_link
                              patch={group_href(@groups_path, group)}
                              class="link link-primary font-medium"
                            >
                              {group.title}
                            </.row_link>
                            <div class="text-xs text-muted font-mono">
                              {Groups.full_slug(group)}
                            </div>
                          </div>
                        </div>
                      </td>
                      <td :if={length(@group_types) > 1}>
                        <span class={[
                          "badge badge-sm",
                          cond do
                            group.type == GroupType.public() -> "badge-success"
                            group.type == GroupType.private() -> "badge-warning"
                            true -> "badge-error"
                          end
                        ]}>
                          {GroupLabels.type(group.type)}
                        </span>
                      </td>
                      <td :if={is_nil(@group_fixed_max)} class="text-sm">{group.max_members}</td>
                      <td>
                        <.role_badge role={role} />
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>

              <.list_pager list={PagedList.my_groups()} pages={@group_lists} />
            <% end %>
          <% end %>

          <%!-- Browse Groups tab --%>
          <%= if @groups_tab == GroupsListTab.browse() do %>
            <div class="mt-4">
              <.form
                for={@browse_groups_form}
                id="browse-groups-form"
                phx-change="browse_groups_filter"
                phx-submit="browse_groups_filter"
              >
                <div class="grid grid-cols-1 md:grid-cols-3 gap-3">
                  <.input
                    field={@browse_groups_form[:title]}
                    type="text"
                    label={gettext("Title")}
                    phx-debounce="300"
                  />
                  <.input
                    field={@browse_groups_form[:type]}
                    type="select"
                    label={gettext("Type")}
                    options={[
                      {gettext("All"), ""}
                      | GroupLabels.type_options(
                          Enum.filter(@group_types, &(&1 in ["public", "private"]))
                        )
                    ]}
                  />
                  <div class="flex items-end">
                    <button
                      type="button"
                      phx-click="browse_groups_clear"
                      class="btn btn-sm btn-ghost"
                    >
                      <.icon name="hero-x-mark-solid" class="size-4" />
                      {gettext("Clear")}
                    </button>
                  </div>
                </div>
              </.form>
            </div>

            <div class="overflow-x-auto mt-4">
              <table id="browse-groups-table" class="table table-zebra w-full">
                <thead>
                  <tr>
                    <th>{gettext("Title")}</th>
                    <th>{gettext("Type")}</th>
                    <th :if={is_nil(@group_fixed_max)}>{gettext("Max members")}</th>
                    <th></th>
                  </tr>
                </thead>
                <tbody id="browse-groups" phx-update="stream">
                  <tr id="browse-groups-empty" class="hidden only:table-row">
                    <td
                      colspan={if(@group_fixed_max, do: 3, else: 4)}
                      class="text-center text-sm text-muted"
                    >
                      {gettext("No results.")}
                    </td>
                  </tr>
                  <tr
                    :for={{dom_id, group} <- @streams.browse_groups}
                    id={dom_id}
                    class={member_of?(@my_groups, group.id) && clickable_row()}
                  >
                    <td class="text-sm font-medium">
                      <div class="flex items-center gap-3">
                        <.entity_icon
                          icon_url={group.icon_url}
                          type={:group}
                          class="size-5 shrink-0 text-muted"
                        />
                        <.row_link
                          :if={member_of?(@my_groups, group.id)}
                          patch={group_href(@groups_path, group)}
                        >
                          {group.title}
                        </.row_link>
                        <span :if={!member_of?(@my_groups, group.id)}>{group.title}</span>
                      </div>
                    </td>
                    <td>
                      <span class={[
                        "badge badge-sm",
                        if(group.type == GroupType.public(),
                          do: "badge-success",
                          else: "badge-warning"
                        )
                      ]}>
                        {GroupLabels.type(group.type)}
                      </span>
                    </td>
                    <td :if={is_nil(@group_fixed_max)} class="text-sm">{group.max_members}</td>
                    <td>
                      <%= cond do %>
                        <% member_of?(@my_groups, group.id) -> %>
                          <span class="badge badge-sm badge-ghost">
                            {gettext("Joined")}
                          </span>
                        <% Enum.any?(@group_pending_requests, fn r -> r.group_id == group.id end) -> %>
                          <span class="badge badge-sm badge-warning">
                            {gettext("Pending")}
                          </span>
                        <% group.type == GroupType.public() -> %>
                          <button
                            phx-click="group_join"
                            phx-value-group_id={group.id}
                            class="btn btn-sm btn-primary"
                          >
                            <.icon name="hero-plus-solid" class="size-4" />
                            {gettext("Join")}
                          </button>
                        <% group.type == GroupType.private() -> %>
                          <button
                            phx-click="group_request_join"
                            phx-value-group_id={group.id}
                            class="btn btn-sm btn-outline btn-primary"
                          >
                            <.icon name="hero-hand-raised-solid" class="size-4" />
                            {gettext("Request")}
                          </button>
                        <% true -> %>
                          <span class="text-xs text-muted">-</span>
                      <% end %>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <div class="mt-4">
              <.pagination
                page={@browse_groups_page}
                total_pages={@browse_groups_total_pages}
                total_count={@browse_groups_total}
                on_prev="browse_groups_prev"
                on_next="browse_groups_next"
              />
            </div>
          <% end %>

          <%!-- Invitations tab --%>
          <%= if @groups_tab == GroupsListTab.invitations() do %>
            <%= if length(@group_invitations) == 0 do %>
              <div class="mt-4 text-sm text-muted">
                {gettext("No results.")}
              </div>
            <% else %>
              <div class="overflow-x-auto mt-4">
                <table id="group-invitations-table" class="table table-zebra w-full">
                  <thead>
                    <tr>
                      <th>{gettext("Group")}</th>
                      <th>{gettext("From")}</th>
                      <th>{gettext("Date")}</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={inv <- @group_invitations}
                      id={"group-inv-" <> to_string(inv.id)}
                    >
                      <td class="text-sm font-mono">{inv.group_title}</td>
                      <td class="text-sm">
                        <.player_card
                          user={invite_user(inv, :sender)}
                          name={inv.sender_name}
                          subtitle={nil}
                          size="sm"
                        />
                      </td>
                      <td class="text-sm whitespace-nowrap">
                        <.timestamp at={inv.inserted_at} />
                      </td>
                      <td class="flex gap-1">
                        <button
                          phx-click="group_accept_invite"
                          phx-value-invite_id={inv.id}
                          class="btn btn-sm btn-primary"
                        >
                          <.icon name="hero-check-solid" class="size-4" />
                          {gettext("Accept")}
                        </button>
                        <button
                          phx-click="group_decline_invite"
                          phx-value-invite_id={inv.id}
                          class="btn btn-sm btn-outline btn-error"
                        >
                          <.icon name="hero-x-mark-solid" class="size-4" />
                          {gettext("Decline")}
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>

              <.list_pager list={PagedList.invitations()} pages={@group_lists} />
            <% end %>
          <% end %>

          <%!-- My Pending Requests tab --%>
          <%= if @groups_tab == GroupsListTab.requests() do %>
            <%= if length(@group_pending_requests) == 0 do %>
              <div class="mt-4 text-sm text-muted">
                {gettext("No results.")}
              </div>
            <% else %>
              <div class="overflow-x-auto mt-4">
                <table id="group-requests-table" class="table table-zebra w-full">
                  <thead>
                    <tr>
                      <th>{gettext("Group")}</th>
                      <th>{gettext("Status")}</th>
                      <th>{gettext("Requested")}</th>
                      <th>{gettext("Actions")}</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={req <- @shown_pending_requests}
                      id={"group-req-" <> to_string(req.id)}
                    >
                      <td class="text-sm font-mono">{req.group.title}</td>
                      <td>
                        <span class="badge badge-sm badge-warning">
                          {if req.status == JoinRequestStatus.pending(),
                            do: gettext("Pending"),
                            else: req.status}
                        </span>
                      </td>
                      <td class="text-sm whitespace-nowrap">
                        <.timestamp at={req.inserted_at} />
                      </td>
                      <td>
                        <button
                          phx-click="group_cancel_request"
                          phx-value-request_id={req.id}
                          class="btn btn-xs btn-outline btn-error"
                          data-confirm
                        >
                          <.icon name="hero-x-mark-solid" class="size-4" />
                          {gettext("Cancel")}
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>

              <.list_pager list={PagedList.requests()} pages={@group_lists} />
            <% end %>
          <% end %>

          <%!-- Sent Invitations tab --%>
          <%= if @groups_tab == GroupsListTab.sent_invitations() do %>
            <%= if @group_sent_invitations == [] do %>
              <div class="mt-4 text-sm text-muted">{gettext("No results.")}</div>
            <% else %>
              <div class="overflow-x-auto mt-4">
                <table id="group-sent-invitations-table" class="table table-zebra w-full">
                  <thead>
                    <tr>
                      <th>{gettext("Group")}</th>
                      <th>{gettext("To")}</th>
                      <th>{gettext("Date")}</th>
                      <th>{gettext("Actions")}</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={inv <- @group_sent_invitations}
                      id={"group-sent-inv-" <> to_string(inv.id)}
                      class={clickable_row()}
                    >
                      <td class="text-sm font-mono">
                        <.row_link patch={group_href(@groups_path, %{id: inv.group_id})}>
                          {inv.group_title}
                        </.row_link>
                      </td>
                      <td class="text-sm">
                        <.player_card
                          user={invite_user(inv, :recipient)}
                          name={inv.recipient_name}
                          subtitle={nil}
                          size="sm"
                        />
                      </td>
                      <td class="text-sm whitespace-nowrap">
                        <.timestamp at={inv.inserted_at} />
                      </td>
                      <td>
                        <button
                          phx-click="group_cancel_invite"
                          phx-value-invite_id={inv.id}
                          class={["btn btn-xs btn-outline btn-error", row_control()]}
                          data-confirm
                        >
                          <.icon name="hero-x-mark-solid" class="size-4" />
                          {gettext("Cancel")}
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>

              <.list_pager list={PagedList.sent_invitations()} pages={@group_lists} />
            <% end %>
          <% end %>
        <% end %>
      </div>
    </div>
    """
  end

  attr :list, :string, required: true
  attr :pages, :map, required: true

  defp list_pager(assigns) do
    assigns = assign(assigns, :of, assigns.pages[assigns.list])

    ~H"""
    <.pagination
      page={@of.page}
      total_pages={@of.total_pages}
      total_count={@of.count}
      on_prev="group_list_prev"
      on_next="group_list_next"
      value={%{list: @list}}
      class="mt-4"
    />
    """
  end

  event("groups_tab", tab: :string)

  def handle_event("groups_tab", %{"tab" => tab}, socket) do
    socket = assign(socket, groups_tab: tab, groups_tab_picked?: true)

    # Stream inserts are consumed by renders even while the browse table is
    # hidden, so refill it when the sub-tab becomes visible.
    socket = if tab == GroupsListTab.browse(), do: reload_browse_groups(socket), else: socket

    {:noreply, socket}
  end

  event("groups_toggle_create")

  def handle_event("groups_toggle_create", _params, socket) do
    {:noreply, patch_groups(socket, create: !socket.assigns.groups_show_create)}
  end

  event("group_random_name")
  # A new random title, what else was typed so far staying.
  def handle_event("group_random_name", _params, socket) do
    params = Map.put(socket.assigns.create_group_form.params, "title", Groups.random_title())
    handle_event("group_validate_create", %{"group" => params}, socket)
  end

  event("group_validate_create", group: {:schema, Gamend.Groups.Group})
  # The slug follows the title until it is typed into.
  def handle_event("group_validate_create", %{"group" => group_params}, socket) do
    auto = Gamend.Slug.slugify(group_params["title"], "")

    group_params =
      if group_params["slug"] in [nil, "", socket.assigns.create_slug_auto],
        do: Map.put(group_params, "slug", auto),
        else: group_params

    changeset =
      Groups.change_group(%Group{}, group_params)
      |> Map.put(:action, :validate)

    {:noreply,
     assign(socket,
       create_group_form: to_form(changeset, as: :group),
       create_slug_auto: auto
     )}
  end

  event("group_create", group: {:schema, Gamend.Groups.Group})

  def handle_event("group_create", %{"group" => group_params}, socket) do
    user = Shared.current_user(socket)

    # A slug left as the title made it is the context's to pick, `-2` when
    # the creator has one of that name already.
    group_params =
      if group_params["slug"] == socket.assigns.create_slug_auto,
        do: Map.delete(group_params, "slug"),
        else: group_params

    case Groups.create_group(user.id, group_params) do
      {:ok, group} ->
        {socket, _group} = save_group_icon(socket, user, group)

        {:noreply,
         socket
         |> put_success_flash()
         |> assign(:groups_show_create, false)
         |> assign(:create_slug_auto, "")
         |> assign(:create_group_form, to_form(Groups.change_group(%Group{}), as: :group))
         |> assign(:groups_tab, GroupsListTab.my_groups())
         |> reload_groups()
         |> patch_groups(create: false)}

      {:error, changeset} ->
        changeset = Map.put(changeset, :action, :validate)

        {:noreply,
         socket
         |> put_flash(:error, gettext("Failed"))
         |> assign(create_group_form: to_form(changeset, as: :group))}
    end
  end

  event("group_icon_cancel", ref: :string)

  def handle_event("group_icon_cancel", %{"ref" => ref}, socket) do
    {:noreply, GroupIconUpload.cancel(socket, ref)}
  end

  event("group_leave", group_id: :uuid)

  def handle_event("group_leave", %{"group_id" => gid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)

    case Groups.leave_group(user.id, gid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_success_flash()
         |> assign(:group_detail, nil)
         |> assign(:group_detail_role, nil)
         |> assign(:group_can, [])
         |> reload_groups()
         |> patch_groups(group: nil, edit: false)}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_join", group_id: :uuid)

  def handle_event("group_join", %{"group_id" => gid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)

    case Groups.join_group(user.id, gid) do
      {:ok, _} ->
        {:noreply, socket |> put_success_flash() |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_request_join", group_id: :uuid)

  def handle_event("group_request_join", %{"group_id" => gid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)

    case Groups.request_join(user.id, gid) do
      {:ok, _} ->
        {:noreply, socket |> put_success_flash() |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_accept_invite", invite_id: :uuid)

  def handle_event("group_accept_invite", %{"invite_id" => iid}, socket) do
    user = Shared.current_user(socket)
    iid = to_string(iid)

    case Groups.accept_invite(user.id, iid) do
      {:ok, _} ->
        {:noreply, socket |> put_success_flash() |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_decline_invite", invite_id: :uuid)

  def handle_event("group_decline_invite", %{"invite_id" => iid}, socket) do
    user = Shared.current_user(socket)
    iid = to_string(iid)

    case Groups.decline_invite(user.id, iid) do
      :ok ->
        {:noreply, socket |> put_success_flash() |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_cancel_request", request_id: :uuid)

  def handle_event("group_cancel_request", %{"request_id" => rid}, socket) do
    user = Shared.current_user(socket)
    rid = to_string(rid)

    case Groups.cancel_join_request(user.id, rid) do
      {:ok, _} ->
        {:noreply, socket |> put_success_flash() |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_cancel_invite", invite_id: :uuid)

  def handle_event("group_cancel_invite", %{"invite_id" => iid}, socket) do
    user = Shared.current_user(socket)
    iid = to_string(iid)

    case Groups.cancel_invite(user.id, iid) do
      :ok ->
        {:noreply,
         socket
         |> put_success_flash()
         |> reload_groups()
         |> assign_pending_invites()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_approve_request", request_id: :uuid)

  def handle_event("group_approve_request", %{"request_id" => rid}, socket) do
    user = Shared.current_user(socket)
    rid = to_string(rid)

    case Groups.approve_join_request(user.id, rid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_success_flash()
         |> load_list(PagedList.join_requests())
         |> reload_group_members()
         |> reload_groups()}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_reject_request", request_id: :uuid)

  def handle_event("group_reject_request", %{"request_id" => rid}, socket) do
    user = Shared.current_user(socket)
    rid = to_string(rid)

    case Groups.reject_join_request(user.id, rid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_success_flash()
         |> load_list(PagedList.join_requests())}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("browse_groups_filter",
    browse_groups: [title: {:optional, :string}, type: {:optional, :string}]
  )

  def handle_event("browse_groups_filter", %{"browse_groups" => filter_params}, socket) do
    title = String.trim(filter_params["title"] || "")
    type = filter_params["type"] || ""

    filters = %{}
    filters = if title != "", do: Map.put(filters, "title", title), else: filters
    filters = if type != "", do: Map.put(filters, "type", type), else: filters

    {:noreply,
     socket
     |> assign(:browse_groups_filters, filters)
     |> assign(:browse_groups_page, 1)
     |> assign(:browse_groups_form, to_form(filter_params, as: :browse_groups))
     |> reload_browse_groups()}
  end

  event("browse_groups_clear")

  def handle_event("browse_groups_clear", _params, socket) do
    {:noreply,
     socket
     |> assign(:browse_groups_filters, %{})
     |> assign(:browse_groups_page, 1)
     |> assign(:browse_groups_form, to_form(%{"title" => "", "type" => ""}, as: :browse_groups))
     |> reload_browse_groups()}
  end

  event("browse_groups_prev")

  def handle_event("browse_groups_prev", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:browse_groups_page) |> reload_browse_groups()}

  event("browse_groups_next")

  def handle_event("browse_groups_next", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:browse_groups_page) |> reload_browse_groups()}

  event("group_close_detail")

  def handle_event("group_close_detail", _params, socket) do
    {:noreply, patch_groups(socket, group: nil, edit: false)}
  end

  event("group_toggle_edit")

  def handle_event("group_toggle_edit", _params, socket) do
    {:noreply, patch_groups(socket, edit: !socket.assigns.group_editing)}
  end

  event("group_validate_edit", group: {:schema, Gamend.Groups.Group})

  # No group open for editing (a stale tab, an event sent by hand).
  def handle_event("group_validate_edit", _params, %{assigns: %{group_detail: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("group_validate_edit", %{"group" => group_params}, socket) do
    changeset =
      Groups.change_group(socket.assigns.group_detail, group_params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, group_edit_form: to_form(changeset, as: :group))}
  end

  event("group_save_edit", group: {:schema, Gamend.Groups.Group})

  # No group open for editing (a stale tab, an event sent by hand).
  def handle_event("group_save_edit", _params, %{assigns: %{group_detail: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("group_save_edit", %{"group" => group_params}, socket) do
    user = Shared.current_user(socket)
    group = socket.assigns.group_detail

    case Groups.update_group(user.id, group.id, group_params) do
      # To the list, as a navigation: a patch would keep the edit form's
      # scroll on the shorter page.
      {:ok, updated} ->
        {socket, _updated} = save_group_icon(socket, user, updated)

        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> push_navigate(to: groups_href(socket.assigns.groups_path, []), replace: true)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, group_edit_form: to_form(changeset, as: :group))}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  event("group_kick", group_id: :uuid, user_id: :uuid)

  def handle_event("group_kick", %{"group_id" => gid, "user_id" => uid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)
    uid = to_string(uid)

    case Groups.kick_member(user.id, gid, uid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> reload_groups()
         |> reload_group_members()}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  event("group_promote", group_id: :uuid, user_id: :uuid)

  def handle_event("group_promote", %{"group_id" => gid, "user_id" => uid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)
    uid = to_string(uid)

    case Groups.promote_member(user.id, gid, uid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> reload_group_members()}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  event("group_demote", group_id: :uuid, user_id: :uuid)

  def handle_event("group_demote", %{"group_id" => gid, "user_id" => uid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)
    uid = to_string(uid)

    case Groups.demote_member(user.id, gid, uid) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> reload_group_members()}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  event("group_set_role", group_id: :uuid, user_id: :uuid, role: :string)

  def handle_event("group_set_role", %{"group_id" => gid, "user_id" => uid} = params, socket) do
    user = Shared.current_user(socket)

    case Groups.set_member_role(user.id, gid, uid, params["role"]) do
      {:ok, _} ->
        {:noreply, socket |> put_success_flash() |> reload_group_members()}

      # Saved as it was.
      {:error, :already_has_role} ->
        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_failure_flash(socket, reason)}
    end
  end

  event("group_list_prev", list: {:in, @group_lists})

  def handle_event("group_list_prev", %{"list" => list}, socket),
    do: {:noreply, turn_list(socket, list, -1)}

  event("group_list_next", list: {:in, @group_lists})

  def handle_event("group_list_next", %{"list" => list}, socket),
    do: {:noreply, turn_list(socket, list, 1)}

  event("group_members_prev")

  def handle_event("group_members_prev", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:group_members_page) |> reload_group_members()}

  event("group_members_next")

  def handle_event("group_members_next", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:group_members_page) |> reload_group_members()}

  event("group_invite_search", value: :string)

  # No group open (a stale tab, an event sent by hand): nobody to search for.
  def handle_event("group_invite_search", _params, %{assigns: %{group_detail: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("group_invite_search", %{"value" => query}, socket) do
    query = String.trim(query)

    # Members are left out by the query: a page of ten, then filtered, could
    # come back empty, and the filter read every member first.
    results =
      Groups.search_invitable_users(socket.assigns.group_detail.id, query,
        page: 1,
        page_size: 10
      )

    {:noreply,
     socket
     |> assign(:invite_search_query, query)
     |> assign(:invite_search_results, results)}
  end

  event("group_invite_user", group_id: :uuid, user_id: :uuid)

  def handle_event("group_invite_user", %{"group_id" => gid, "user_id" => uid}, socket) do
    user = Shared.current_user(socket)
    gid = to_string(gid)
    uid = to_string(uid)

    case Groups.invite_to_group(user.id, gid, uid) do
      # They had asked to join, and are a member now: off the lists.
      {:ok, :request_approved} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign(
           :invite_search_results,
           Enum.reject(socket.assigns.invite_search_results, &(&1.id == uid))
         )
         |> assign(
           :invite_friends,
           Enum.reject(socket.assigns.invite_friends, &(&1.id == uid))
         )
         |> reload_group_members()}

      # Still on the lists, marked Invited, and under the group's invites.
      {:ok, _invite} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Success."))
         |> assign_pending_invites()}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  event("group_link_create")
  # Making one replaces the old link, so this is also New link.
  def handle_event("group_link_create", _params, socket) do
    user = Shared.current_user(socket)
    group = socket.assigns.group_detail

    case group && Groups.create_invite_link(user.id, group.id) do
      {:ok, _link} ->
        {:noreply, assign_invite_link(socket)}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}

      nil ->
        {:noreply, socket}
    end
  end

  event("group_link_delete")

  def handle_event("group_link_delete", _params, socket) do
    user = Shared.current_user(socket)
    group = socket.assigns.group_detail

    case group && Groups.delete_invite_link(user.id, group.id) do
      :ok ->
        {:noreply, assign(socket, group_invite_link: nil, group_invite_link_url: nil)}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}

      nil ->
        {:noreply, socket}
    end
  end

  # The sub-tabs this host has: no Find without a listed type, no requests
  # without a private one (unless some are still pending from before).
  defp sub_tabs(assigns) do
    count = &assigns.group_lists[&1].count

    [
      {GroupsListTab.my_groups(), gettext("Groups") <> " (#{assigns.groups_count})"},
      assigns.groups_browse? && {"browse", gettext("Find groups")},
      {GroupsListTab.invitations(),
       gettext("Invitations") <> " (#{count.(PagedList.invitations())})"},
      (assigns.group_requests? or assigns.group_pending_requests != []) &&
        {"requests", gettext("My requests") <> " (#{count.(PagedList.requests())})"},
      {"sent_invitations",
       gettext("Sent invitations") <> " (#{count.(PagedList.sent_invitations())})"}
    ]
    |> Enum.filter(& &1)
  end

  # A group's own URL on this tab: by its slug, or by its id when only that
  # is at hand (a sent invitation's).
  defp group_href(path, %Group{} = group), do: groups_href(path, group: Groups.full_slug(group))
  defp group_href(path, %{id: id}), do: groups_href(path, group: id)

  defp member_of?(my_groups, group_id),
    do: Enum.any?(my_groups, fn {g, _role} -> g.id == group_id end)

  # Whose name a slug starts with: the reader's for a new group.
  defp owner_name(socket) do
    case Shared.current_user(socket) do
      %{username: username} when is_binary(username) and username != "" -> username
      _none -> nil
    end
  end

  defp slug_owner([owner, _slug]), do: owner
  defp slug_owner(_id), do: nil

  attr :field, Phoenix.HTML.FormField, required: true
  attr :owner, :string, default: nil, doc: "the username the slug follows, nil for none"

  # A group's slug, with the address it makes: `owner/slug`.
  defp slug_input(assigns) do
    ~H"""
    <div>
      <.input field={@field} type="text" label={gettext("Slug")} autocomplete="off" />
      <p :if={@owner} class="mt-1 text-xs text-muted font-mono">
        {@owner}/{@field.value}
      </p>
    </div>
    """
  end

  # Whether the reader has anything to do to members: the Actions column.
  defp manages_members?(can),
    do: GroupPermission.kick() in can or GroupPermission.manage_roles() in can

  defp acts_on?(role, permission, member),
    do: Roles.can?(role, permission) and Roles.outranks?(role, member.role)

  defp put_success_flash(socket), do: LiveHelpers.put_success(socket, gettext("Success."))

  defp put_failure_flash(socket, reason) do
    LiveHelpers.put_failure(socket, LiveHelpers.failure_message(gettext("Failed"), reason))
  end

  @doc "Reloads the user's group lists (mine, invitations, requests, browse)."
  def reload_groups(socket) do
    user = Shared.current_user(socket)

    if user do
      socket
      |> assign(:groups_count, Groups.count_user_groups(user.id))
      # Whole: Browse asks them which of its groups the reader is in, or asked
      # to join. A page of each is drawn.
      |> assign(:my_groups, Groups.list_user_groups_with_role(user.id))
      |> assign(:group_pending_requests, Groups.list_user_pending_requests(user.id))
      |> load_list(PagedList.my_groups())
      |> load_list(PagedList.invitations())
      |> load_list(PagedList.requests())
      |> load_list(PagedList.sent_invitations())
      |> assign(:group_unread_counts, %{})
      |> follow_invitations()
      |> reload_browse_groups()
    else
      socket
    end
  end

  @doc """
  The open group after someone in it was given another role: its members, and
  what the reader may do there, which is theirs to lose or gain while they look.
  """
  def role_changed(%{assigns: %{group_detail: %{id: group_id}}} = socket, group_id) do
    case Groups.get_membership(group_id, Shared.current_user(socket).id) do
      %{role: role} ->
        socket
        |> assign(:group_detail_role, role)
        |> assign(:group_can, Roles.get(role).permissions)
        |> load_list(PagedList.join_requests())
        |> assign_invite_link()
        |> assign_pending_invites()
        |> reload_group_members()
        |> apply_edit_param(socket.assigns.group_editing)

      nil ->
        socket
    end
  end

  def role_changed(socket, _group_id), do: socket

  defp turn_list(socket, list, step) do
    lists = Map.update!(socket.assigns.group_lists, list, &%{&1 | page: &1.page + step})
    socket |> assign(:group_lists, lists) |> load_list(list)
  end

  defp load_list(socket, PagedList.my_groups() = list),
    do: put_slice(socket, list, :shown_my_groups, socket.assigns.my_groups)

  defp load_list(socket, PagedList.requests() = list),
    do: put_slice(socket, list, :shown_pending_requests, socket.assigns.group_pending_requests)

  defp load_list(socket, PagedList.invitations() = list) do
    user_id = Shared.current_user(socket).id

    put_page(socket, list, :group_invitations, Groups.count_invitations(user_id), fn window ->
      Groups.list_invitations(user_id, window)
    end)
  end

  defp load_list(socket, PagedList.sent_invitations() = list) do
    user_id = Shared.current_user(socket).id
    count = Groups.count_sent_invitations(user_id)

    put_page(socket, list, :group_sent_invitations, count, fn window ->
      Groups.list_sent_invitations(user_id, window)
    end)
  end

  # Of the group that is open, for those who answer them.
  defp load_list(socket, PagedList.join_requests() = list) do
    if GroupPermission.approve_requests() in socket.assigns.group_can,
      do: load_join_requests(socket, list),
      else: put_slice(socket, list, :group_join_requests, [])
  end

  defp load_list(socket, PagedList.pending_invites() = list),
    do: put_slice(socket, list, :shown_pending_invites, socket.assigns.group_pending_invites)

  defp load_join_requests(%{assigns: %{group_detail: %{id: group_id}}} = socket, list) do
    user_id = Shared.current_user(socket).id
    count = Groups.count_join_requests(group_id)

    put_page(socket, list, :group_join_requests, count, fn window ->
      case Groups.list_join_requests(user_id, group_id, window) do
        {:ok, requests} -> requests
        {:error, _reason} -> []
      end
    end)
  end

  defp put_page(socket, list, key, count, read) do
    total_pages = LiveHelpers.total_pages(count, @list_page_size)
    page = LiveHelpers.clamp_page(socket.assigns.group_lists[list].page, total_pages)

    socket
    |> assign(key, read.(page: page, page_size: @list_page_size))
    |> put_list(list, %{page: page, count: count, total_pages: total_pages})
  end

  defp put_slice(socket, list, key, rows) do
    slice = LiveHelpers.slice_page(rows, socket.assigns.group_lists[list].page, @list_page_size)
    socket |> assign(key, slice.rows) |> put_list(list, Map.delete(slice, :rows))
  end

  defp put_list(socket, list, of),
    do: assign(socket, :group_lists, Map.put(socket.assigns.group_lists, list, of))

  @doc "Reloads only the directory of groups to browse: a group the reader is not in moved."
  def reload_browse_groups(socket) do
    page = socket.assigns.browse_groups_page
    page_size = socket.assigns.browse_groups_page_size
    filters = socket.assigns.browse_groups_filters

    groups = Groups.list_groups(filters, page: page, page_size: page_size)
    total = Groups.count_list_groups(filters)
    total_pages = LiveHelpers.total_pages(total, page_size)

    socket
    |> stream(:browse_groups, groups, reset: true, dom_id: &"browse-group-#{&1.id}")
    |> assign(:browse_groups_total, total)
    |> assign(:browse_groups_total_pages, total_pages)
  end

  @doc """
  Applies the part of the tab that lives in the URL: `create=1` opens the create
  form, `group=<id>` one of the user's groups and `edit=1` its edit form. A
  reconnect re-mounts the page, and a form has to be in the new render for
  LiveView to recover what was typed into it.
  """
  def apply_params(socket, params) do
    socket
    |> apply_create_param(params["create"] == "1")
    |> apply_detail_param(params["group"], params["edit"] == "1")
  end

  # Re-applying the current state keeps what was typed into its form so far.
  defp apply_create_param(%{assigns: %{groups_show_create: show}} = socket, show), do: socket

  defp apply_create_param(socket, true) do
    changeset = Groups.change_new_group()

    assign(socket,
      groups_show_create: true,
      create_slug_auto: Ecto.Changeset.get_field(changeset, :slug),
      create_group_form: to_form(changeset, as: :group)
    )
  end

  defp apply_create_param(socket, false), do: assign(socket, :groups_show_create, false)

  defp apply_detail_param(socket, nil, _edit?), do: close_group_detail(socket)

  defp apply_detail_param(%{assigns: %{group_detail_ref: ref}} = socket, ref, edit?),
    do: apply_edit_param(socket, edit?)

  defp apply_detail_param(%{assigns: %{group_detail: %{id: gid}}} = socket, gid, edit?),
    do: apply_edit_param(socket, edit?)

  defp apply_detail_param(socket, ref, edit?),
    do: socket |> load_group_detail(ref) |> apply_edit_param(edit?)

  defp apply_edit_param(socket, edit?) do
    %{group_can: can, group_editing: editing?, group_detail: group} = socket.assigns

    cond do
      not edit? or GroupPermission.edit() not in can ->
        close_edit(socket)

      editing? ->
        socket

      true ->
        assign(socket,
          group_editing: true,
          group_edit_form: to_form(Groups.change_group(group), as: :group)
        )
    end
  end

  # A file picked on the form goes with it, or the next edit would open with it.
  defp close_edit(%{assigns: %{group_editing: true}} = socket) do
    socket
    |> GroupIconUpload.cancel_all()
    |> assign(group_editing: false, group_edit_form: nil)
  end

  defp close_edit(socket),
    do: assign(socket, group_editing: false, group_edit_form: nil)

  defp patch_groups(socket, changes) do
    state = [
      create: socket.assigns.groups_show_create,
      group: socket.assigns.group_detail_ref,
      edit: socket.assigns.group_editing
    ]

    query =
      state
      |> Keyword.merge(changes)
      |> Enum.flat_map(fn
        {_key, value} when value in [nil, false] -> []
        {key, true} -> [{key, "1"}]
        {key, value} -> [{key, value}]
      end)

    push_patch(socket, to: groups_href(socket.assigns.groups_path, query), replace: true)
  end

  # The tab's own URL: the settings page's, or the page it is on its own
  # (`GamendWeb.UserLive.Groups`, Forge's and Gamend Cloud's Groups), where
  # one group is a path under the list's (`GroupLinks.under/2`).
  defp groups_href(nil, query), do: ~p"/users/settings?#{[tab: "groups"] ++ query}"

  defp groups_href(path, query) do
    {group, query} = Keyword.pop(query, :group)
    path = if group, do: GroupLinks.under(path, group), else: path

    if query == [], do: path, else: path <> "?" <> URI.encode_query(query)
  end

  defp close_group_detail(socket) do
    if group = socket.assigns.group_detail, do: Groups.unsubscribe_group(group.id)

    socket
    |> assign(:group_detail, nil)
    |> assign(:group_detail_ref, nil)
    |> assign(:group_detail_owner, nil)
    |> assign(:group_detail_role, nil)
    |> assign(:group_can, [])
    |> assign(:group_members, [])
    |> assign(:group_members_total, 0)
    |> assign(:group_members_total_pages, 0)
    |> assign(:invite_search_query, "")
    |> assign(:invite_search_results, [])
    |> assign(:invite_friends, [])
    |> assign(:group_editing, false)
    |> assign(:group_edit_form, nil)
    |> assign(:group_join_requests, [])
    |> put_list(PagedList.join_requests(), %{page: 1, count: 0, total_pages: 0})
    |> put_list(PagedList.pending_invites(), %{page: 1, count: 0, total_pages: 0})
  end

  # Only the user's own groups open: the slug or id arrives in the URL, and a
  # hidden group's member list is not for anyone who can guess it.
  defp load_group_detail(socket, ref) do
    user = Shared.current_user(socket)
    group = Groups.get_group_by_full_slug(ref)
    membership = group && Groups.get_membership(group.id, user.id)

    case membership do
      %{role: role} ->
        friends = Friends.list_friends_for_user(user.id)
        member_ids = Groups.member_ids_among(group.id, Enum.map(friends, & &1.id))
        friends_not_in_group = Enum.reject(friends, &MapSet.member?(member_ids, &1.id))

        ref = Groups.full_slug(group)

        socket = close_group_detail(socket)
        # For who is given another role while it is open (`role_changed/2`).
        if connected?(socket), do: Groups.subscribe_group(group.id)

        socket
        |> assign(:group_detail, group)
        |> assign(:group_detail_ref, ref)
        |> assign(:group_detail_owner, ref |> String.split("/") |> slug_owner())
        |> assign(:group_detail_role, role)
        |> assign(:group_can, Roles.get(role).permissions)
        |> assign(:group_members_page, 1)
        |> assign(:invite_friends, friends_not_in_group)
        |> load_list(PagedList.join_requests())
        |> assign_invite_link()
        |> assign_pending_invites()
        |> reload_group_members()

      _ ->
        socket
        |> close_group_detail()
        |> put_flash(:error, gettext("Not found"))
    end
  end

  # The group's invite link, for those who may invite to copy: the link
  # itself, and its full URL on this host (`GroupLinks.join_url/2`).
  defp assign_invite_link(socket) do
    %{group_can: can, group_links?: links?, group_detail: group} = socket.assigns

    link =
      if links? and GroupPermission.invite() in can, do: Groups.get_invite_link(group.id)

    socket
    |> assign(:group_invite_link, link)
    |> assign(:group_invite_link_url, link && GroupLinks.join_url(socket, link.token))
  end

  # The group's pending invitations, for those who may invite: listed under
  # Invite to cancel, a page at a time, and all of them what marks a search
  # result or friend Invited rather than offering them again.
  defp assign_pending_invites(socket) do
    socket
    |> assign(:group_pending_invites, pending_invites(socket, socket.assigns.group_detail))
    |> load_list(PagedList.pending_invites())
  end

  defp pending_invites(_socket, nil), do: []

  defp pending_invites(socket, group) do
    case Groups.list_group_invites(Shared.current_user(socket).id, group.id,
           page_size: Gamend.Query.unpaginated_limit()
         ) do
      {:ok, invites} -> invites
      {:error, _reason} -> []
    end
  end

  defp invited?(invites, user_id), do: Enum.any?(invites, &(&1.recipient_id == user_id))

  # Until the reader picks a tab, the page opens on Invitations while some
  # are pending, so someone an invite sent here finds it rather than an empty
  # list, and goes back to their groups once none are left.
  defp follow_invitations(%{assigns: %{groups_tab_picked?: true}} = socket), do: socket

  defp follow_invitations(socket) do
    tab =
      if socket.assigns.group_invitations != [],
        do: GroupsListTab.invitations(),
        else: GroupsListTab.my_groups()

    assign(socket, :groups_tab, tab)
  end

  defp reload_group_members(socket) do
    group = socket.assigns.group_detail

    if group do
      page = socket.assigns.group_members_page
      page_size = socket.assigns.group_members_page_size

      members = Groups.get_group_members_paginated(group.id, page: page, page_size: page_size)
      total = Groups.count_group_members(group.id)
      total_pages = LiveHelpers.total_pages(total, page_size)

      socket
      |> assign(:group_members, members)
      |> assign(:group_members_total, total)
      |> assign(:group_members_total_pages, total_pages)
    else
      socket
    end
  end

  # An image of one's own for the group's icon (`GamendWeb.GroupIconUpload`),
  # made the icon once the form is saved, its trouble a flash.
  defp save_group_icon(socket, user, group) do
    case GroupIconUpload.save(socket, user, group) do
      {socket, group, nil} -> {socket, group}
      {socket, group, error} -> {put_flash(socket, :error, error), group}
    end
  end

  # An invite's sender or recipient as the avatar reads one: their id and the
  # avatar the invite was read with (`Gamend.Groups.Invites`).
  defp invite_user(inv, :sender),
    do: %{id: inv.sender_id, profile_url: Map.get(inv, :sender_profile_url)}

  defp invite_user(inv, :recipient),
    do: %{id: inv.recipient_id, profile_url: Map.get(inv, :recipient_profile_url)}
end
