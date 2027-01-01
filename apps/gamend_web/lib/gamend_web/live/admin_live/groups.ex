defmodule GamendWeb.AdminLive.Groups do
  use GamendWeb, :live_view

  import GamendWeb.GroupRoleComponents

  alias GamendWeb.AdminSelection

  alias Gamend.Groups
  alias Gamend.Groups.Roles
  alias GamendWeb.AdminLive.Shared
  alias GamendWeb.LiveHelpers

  require Gamend.Groups.GroupType, as: GroupType
  require GamendWeb.FormName, as: FormName
  require Gamend.SortKey, as: SortKey
  require GamendWeb.UrlParam, as: UrlParam

  @filter_keys ~w(title type min_members max_members)

  use GamendWeb.UrlState,
    reload: :reload_view,
    keys: [
      groups_page: [param: UrlParam.page()],
      groups_page_size: [param: UrlParam.page_size()],
      sort_by: [param: UrlParam.sort()],
      filters: [keys: @filter_keys],
      members_of: [param: UrlParam.members()],
      members_page: [],
      members_page_size: [min: 25]
    ]

  require Gamend.Groups.GroupRole, as: GroupRole

  @impl true
  def mount(_params, _session, socket) do
    Groups.subscribe_groups()

    socket =
      socket
      |> assign(:groups_page, 1)
      |> assign(:groups_page_size, 25)
      |> assign(:filters, %{})
      |> assign(:sort_by, SortKey.updated_at())
      |> assign(:selected_group, nil)
      |> assign(:form, nil)
      |> assign(:members, [])
      |> assign(:members_of, nil)
      |> assign(:members_page, 1)
      |> assign(:members_page_size, 50)
      |> assign(:members_count, 0)
      |> assign(:members_total_pages, 0)
      |> assign(:selected_ids, MapSet.new())
      |> reload_groups()

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/groups" />

        <div class="card bg-base-200">
          <div class="card-body">
            <div class="flex flex-wrap items-center justify-between gap-3">
              <h2 class="card-title">Groups ({@count})</h2>
              <button
                type="button"
                phx-click="bulk_delete"
                data-confirm
                class="btn btn-sm btn-outline btn-error"
                disabled={MapSet.size(@selected_ids) == 0}
              >
                <.icon name="hero-trash-solid" class="size-4" />
                Delete selected ({MapSet.size(@selected_ids)})
              </button>
            </div>

            <form phx-change="filter" phx-no-unused-field id="groups-filter-form">
              <div class="flex items-center gap-3 mt-4">
                <label class="text-sm text-muted">Sort by:</label>
                <select
                  name="sort_by"
                  class="select select-bordered select-sm"
                  phx-change="sort"
                >
                  <option value={SortKey.updated_at()} selected={@sort_by == SortKey.updated_at()}>
                    Updated (newest)
                  </option>
                  <option
                    value={SortKey.updated_at_asc()}
                    selected={@sort_by == SortKey.updated_at_asc()}
                  >
                    Updated (oldest)
                  </option>
                  <option value={SortKey.inserted_at()} selected={@sort_by == SortKey.inserted_at()}>
                    Created (newest)
                  </option>
                  <option
                    value={SortKey.inserted_at_asc()}
                    selected={@sort_by == SortKey.inserted_at_asc()}
                  >
                    Created (oldest)
                  </option>
                  <option value="title" selected={@sort_by == "title"}>Title (A-Z)</option>
                  <option value="title_desc" selected={@sort_by == "title_desc"}>
                    Title (Z-A)
                  </option>
                  <option value="max_members" selected={@sort_by == "max_members"}>
                    Max members (desc)
                  </option>
                  <option value="max_members_asc" selected={@sort_by == "max_members_asc"}>
                    Max members (asc)
                  </option>
                </select>
              </div>

              <div class="overflow-x-auto mt-4">
                <table class="table table-zebra w-full min-w-[48rem]">
                  <thead>
                    <tr>
                      <th class="w-10">
                        <input
                          type="checkbox"
                          class="checkbox checkbox-sm"
                          phx-click="toggle_select_all"
                          checked={@groups != [] && MapSet.size(@selected_ids) == length(@groups)}
                        />
                      </th>
                      <th>ID</th>
                      <th>Title</th>
                      <th>Type</th>
                      <th>Members (Cap)</th>
                      <th>Creator</th>
                      <th>Created</th>
                      <th>Updated</th>
                      <th>Actions</th>
                    </tr>
                    <tr>
                      <th></th>
                      <th></th>
                      <th>
                        <input
                          type="text"
                          name="title"
                          value={@filters["title"]}
                          class="input input-bordered input-xs w-full"
                          placeholder="Filter..."
                          phx-debounce="300"
                        />
                      </th>
                      <th>
                        <select name="type" class="select select-bordered select-xs w-full">
                          <option value="" selected={@filters["type"] == ""}>All</option>
                          <option
                            value={GroupType.public()}
                            selected={@filters["type"] == GroupType.public()}
                          >
                            Public
                          </option>
                          <option
                            value={GroupType.private()}
                            selected={@filters["type"] == GroupType.private()}
                          >
                            Private
                          </option>
                          <option
                            value={GroupType.hidden()}
                            selected={@filters["type"] == GroupType.hidden()}
                          >
                            Hidden
                          </option>
                        </select>
                      </th>
                      <th class="flex gap-1">
                        <input
                          type="number"
                          name="min_members"
                          value={@filters["min_members"]}
                          class="input input-bordered input-xs w-20"
                          placeholder="Min cap"
                          phx-debounce="300"
                        />
                        <input
                          type="number"
                          name="max_members"
                          value={@filters["max_members"]}
                          class="input input-bordered input-xs w-20"
                          placeholder="Max cap"
                          phx-debounce="300"
                        />
                      </th>
                      <th></th>
                      <th></th>
                      <th></th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={g <- @groups}
                      id={"admin-group-" <> to_string(g.id)}
                      phx-click="edit_group"
                      phx-value-id={g.id}
                      class={clickable_row()}
                    >
                      <td class="w-10">
                        <input
                          type="checkbox"
                          class="checkbox checkbox-sm"
                          phx-click="toggle_select"
                          phx-value-id={g.id}
                          checked={MapSet.member?(@selected_ids, g.id)}
                        />
                      </td>
                      <td class="font-mono text-sm">{g.id}</td>
                      <td class="text-sm">
                        <button
                          type="button"
                          phx-click="edit_group"
                          phx-value-id={g.id}
                          class="link link-hover"
                        >
                          {g.title || "-"}
                        </button>
                      </td>
                      <td class="text-sm">
                        <%= cond do %>
                          <% g.type == GroupType.public() -> %>
                            <span class="badge badge-success badge-sm">Public</span>
                          <% g.type == GroupType.private() -> %>
                            <span class="badge badge-warning badge-sm">Private</span>
                          <% true -> %>
                            <span class="badge badge-info badge-sm">Hidden</span>
                        <% end %>
                      </td>
                      <td class="text-sm">
                        {Groups.count_group_members(g.id)} / {g.max_members}
                      </td>
                      <td class="font-mono text-sm">{g.creator_id}</td>
                      <td class="text-sm">
                        <.timestamp at={g.inserted_at} />
                      </td>
                      <td class="text-sm">
                        <.timestamp at={g.updated_at} />
                      </td>
                      <td class="text-sm">
                        <div class="flex flex-wrap gap-1">
                          <button
                            type="button"
                            phx-click="view_members"
                            phx-value-id={g.id}
                            class="btn btn-xs btn-outline btn-accent"
                          >
                            Members
                          </button>
                          <button
                            type="button"
                            phx-click="delete_group"
                            phx-value-id={g.id}
                            data-confirm
                            class="btn btn-xs btn-outline btn-error"
                          >
                            <.icon name="hero-trash-solid" class="size-4" /> Delete
                          </button>
                        </div>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </form>

            <div class="mt-4">
              <.pagination
                page={@groups_page}
                total_pages={@groups_total_pages}
                total_count={@count}
                page_size={@groups_page_size}
                on_prev="admin_groups_prev"
                on_next="admin_groups_next"
                on_page_size="admin_groups_page_size"
              />
            </div>
          </div>
        </div>

        <%!-- What the host and its plugins declare (`group_roles/0`) --%>
        <div :if={Roles.custom?()} id="group-roles" class="card bg-base-200">
          <div class="card-body">
            <h2 class="card-title">Roles</h2>
            <div class="overflow-x-auto">
              <table class="table table-zebra w-full">
                <thead>
                  <tr>
                    <th>Role</th>
                    <th>Name</th>
                    <th>Permissions</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={role <- Roles.all()} id={"group-role-#{role.name}"}>
                    <td><.role_badge role={role.name} /></td>
                    <td class="font-mono text-sm">{role.name}</td>
                    <td class="text-sm">{Enum.join(role.permissions, ", ")}</td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>

    <%!-- Edit modal --%>
    <%= if @selected_group && @form do %>
      <div class="modal modal-open">
        <div class="modal-box">
          <.pop_head title="Edit Group" phx-click="cancel_edit" />

          <.form for={@form} id="group-edit-form" phx-submit="save_group">
            <.input field={@form[:title]} type="text" label="Title" />
            <.input field={@form[:slug]} type="text" label="Slug (unique per creator)" />
            <.input field={@form[:description]} type="text" label="Description" />
            <.input field={@form[:icon_url]} type="text" label="Icon URL (optional)" />
            <.input
              field={@form[:type]}
              type="select"
              label="Type"
              options={
                for type <- Enum.uniq(Groups.types() ++ [@selected_group.type]),
                    do: {String.capitalize(type), type}
              }
            />
            <.input field={@form[:max_members]} type="number" label="Max members" />

            <div class="form-control">
              <label class="label">Metadata (JSON)</label>
              <textarea name="group[metadata]" class="textarea textarea-bordered" rows="4"><%= Jason.encode!(@selected_group.metadata || %{}) %></textarea>
            </div>

            <div class="mt-4 text-sm text-muted space-y-1">
              <div>
                Creator: <span class="font-mono">{@selected_group.creator_id}</span>
              </div>
              <div>
                Created:
                <span class="font-mono">
                  <.timestamp at={@selected_group.inserted_at} />
                </span>
              </div>
              <div>
                Updated:
                <span class="font-mono">
                  <.timestamp at={@selected_group.updated_at} />
                </span>
              </div>
            </div>

            <div class="modal-action">
              <button type="button" phx-click="cancel_edit" class="btn">
                <.icon name="hero-x-mark-solid" class="size-5" /> Cancel
              </button>
              <button type="submit" class="btn btn-primary">
                <.icon name="hero-check-solid" class="size-5" /> Save
              </button>
            </div>
          </.form>
        </div>
      </div>
    <% end %>

    <%!-- Members modal --%>
    <%= if @selected_group && @members != [] && @form == nil do %>
      <div class="modal modal-open">
        <div class="modal-box max-w-4xl">
          <.pop_head
            title={"Members of \"#{@selected_group.title}\" (#{@members_count})"}
            phx-click="close_members"
          />

          <div class="overflow-x-auto mt-4">
            <table class="table table-zebra w-full min-w-[36rem]">
              <thead>
                <tr>
                  <th>User ID</th>
                  <th>Name</th>
                  <th>Role</th>
                  <th>Joined</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={m <- @members} id={"member-" <> to_string(m.id)}>
                  <td class="font-mono text-sm">{m.user_id}</td>
                  <td class="text-sm">
                    <.player_card
                      user={m.user}
                      name={user_display(m.user)}
                      subtitle={nil}
                      size="sm"
                    />
                  </td>
                  <td class="text-sm">
                    <.role_badge role={m.role} />
                  </td>
                  <td class="text-sm">
                    <.timestamp at={m.inserted_at} />
                  </td>
                  <td class="text-sm">
                    <div class="flex flex-wrap gap-1">
                      <.role_form
                        :if={Roles.custom?()}
                        id={"member-role-#{m.user_id}"}
                        member={m}
                        roles={Roles.all()}
                        on_save="set_member_role"
                      />
                      <%= if not Roles.custom?() and m.role != GroupRole.admin() do %>
                        <button
                          type="button"
                          phx-click="promote_member"
                          phx-value-group-id={m.group_id}
                          phx-value-user-id={m.user_id}
                          class="btn btn-xs btn-outline btn-info"
                        >
                          <.icon name="hero-arrow-up-solid" class="size-4" /> Promote
                        </button>
                      <% end %>
                      <%= if not Roles.custom?() and m.role == GroupRole.admin() do %>
                        <button
                          type="button"
                          phx-click="demote_member"
                          phx-value-group-id={m.group_id}
                          phx-value-user-id={m.user_id}
                          class="btn btn-xs btn-outline btn-warning"
                        >
                          <.icon name="hero-arrow-down-solid" class="size-4" /> Demote
                        </button>
                      <% end %>
                      <button
                        type="button"
                        phx-click="kick_member"
                        phx-value-group-id={m.group_id}
                        phx-value-user-id={m.user_id}
                        data-confirm
                        class="btn btn-xs btn-outline btn-error"
                      >
                        <.icon name="hero-user-minus-solid" class="size-4" /> Kick
                      </button>
                    </div>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <.pagination
            class="mt-4"
            page={@members_page}
            total_pages={@members_total_pages}
            total_count={@members_count}
            page_size={@members_page_size}
            on_prev="members_prev"
            on_next="members_next"
            on_page_size="members_page_size"
          />

          <div class="modal-action">
            <button type="button" phx-click="close_members" class="btn">
              <.icon name="hero-x-mark-solid" class="size-5" /> Close
            </button>
          </div>
        </div>
      </div>
    <% end %>
    """
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  event("filter")
  @impl true
  def handle_event("filter", params, socket) do
    # The sort select is inside the filter form, so extract it
    sort_by = Map.get(params, "sort_by", socket.assigns[:sort_by] || SortKey.updated_at())

    {:noreply,
     socket
     |> assign(:filters, Map.drop(params, ["sort_by"]))
     |> assign(:sort_by, sort_by)
     |> assign(:groups_page, 1)
     |> reload_groups()}
  end

  event("sort", sort_by: :string)
  @impl true
  def handle_event("sort", %{"sort_by" => sort_by}, socket) do
    {:noreply,
     socket
     |> assign(:sort_by, sort_by)
     |> assign(:groups_page, 1)
     |> reload_groups()}
  end

  event("toggle_select", id: :uuid)
  @impl true
  def handle_event("toggle_select", %{"id" => id}, socket),
    do: {:noreply, AdminSelection.toggle(socket, id, group_ids(socket.assigns.groups))}

  event("toggle_select_all")
  @impl true
  def handle_event("toggle_select_all", _params, socket),
    do: {:noreply, AdminSelection.toggle_all(socket, group_ids(socket.assigns.groups || []))}

  event("bulk_delete")
  @impl true
  def handle_event("bulk_delete", _params, socket) do
    ids = socket.assigns[:selected_ids] |> MapSet.to_list()

    {deleted, failed} =
      Enum.reduce(ids, {0, 0}, fn id, {d, f} ->
        case Groups.admin_delete_group(id) do
          {:ok, _} -> {d + 1, f}
          {:error, _} -> {d, f + 1}
        end
      end)

    socket = assign(socket, :selected_ids, MapSet.new())

    socket =
      cond do
        failed == 0 ->
          put_flash(
            socket,
            :info,
            ngettext("Deleted %{count} group", "Deleted %{count} groups", deleted)
          )

        deleted == 0 ->
          put_flash(socket, :error, "Failed to delete selected groups")

        true ->
          put_flash(
            socket,
            :error,
            ngettext(
              "Deleted %{count} group; %{failed} failed",
              "Deleted %{count} groups; %{failed} failed",
              deleted,
              failed: failed
            )
          )
      end

    {:noreply, reload_groups(socket)}
  end

  event("edit_group", id: :uuid)
  @impl true
  def handle_event("edit_group", %{"id" => id}, socket) do
    Shared.with_record(socket, Groups.get_group(to_string(id)), fn group ->
      form = group |> Groups.change_group() |> to_form(as: FormName.group())

      {:noreply,
       socket
       |> assign(:selected_group, group)
       |> assign(:form, form)
       |> assign(:members, [])}
    end)
  end

  event("cancel_edit")
  @impl true
  def handle_event("cancel_edit", _, socket) do
    {:noreply,
     socket
     |> assign(:selected_group, nil)
     |> assign(:form, nil)}
  end

  event("save_group", group: {:schema, Gamend.Groups.Group})
  @impl true
  # Nothing open to save: a stale tab, or an event sent by hand.
  def handle_event("save_group", _params, %{assigns: %{selected_group: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("save_group", %{"group" => params}, socket) do
    group = socket.assigns.selected_group

    # Text that is not a JSON object is refused rather than saved as %{},
    # which would wipe the group's metadata behind a success flash.
    # literal-ok: the form field's name
    case GamendWeb.JsonField.put_parsed(params, "metadata") do
      {:ok, params} -> do_save_group(socket, group, params)
      :error -> {:noreply, put_flash(socket, :error, "Metadata must be a JSON object")}
    end
  end

  event("delete_group", id: :uuid)
  @impl true
  def handle_event("delete_group", %{"id" => id}, socket) do
    group_id = to_string(id)

    case Groups.admin_delete_group(group_id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Group deleted")
         |> reload_groups()}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message("Failed to delete group", reason))}
    end
  end

  event("view_members", id: :uuid)
  @impl true
  def handle_event("view_members", %{"id" => id}, socket) do
    Shared.with_record(socket, Groups.get_group(to_string(id)), fn group ->
      {:noreply,
       socket
       |> assign(:selected_group, group)
       |> assign(:members_of, group.id)
       |> assign(:members_page, 1)
       |> load_members()
       |> assign(:form, nil)}
    end)
  end

  event("members_prev")

  def handle_event("members_prev", _, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:members_page) |> load_members()}

  event("members_next")

  def handle_event("members_next", _, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:members_page) |> load_members()}

  event("members_page_size", size: :string)

  def handle_event("members_page_size", %{"size" => size}, socket) do
    socket =
      LiveHelpers.put_page_size(socket, size,
        min: 25,
        size_key: :members_page_size,
        page_key: :members_page
      )

    {:noreply, load_members(socket)}
  end

  event("close_members")
  @impl true
  def handle_event("close_members", _, socket) do
    {:noreply,
     socket
     |> assign(:selected_group, nil)
     |> assign(:members_of, nil)
     |> assign(:members, [])}
  end

  event("promote_member", "group-id": :uuid, "user-id": :uuid)
  @impl true
  def handle_event("promote_member", %{"group-id" => gid, "user-id" => uid}, socket),
    do: set_member_role(socket, gid, uid, GroupRole.admin())

  event("demote_member", "group-id": :uuid, "user-id": :uuid)
  @impl true
  def handle_event("demote_member", %{"group-id" => gid, "user-id" => uid}, socket),
    do: set_member_role(socket, gid, uid, GroupRole.member())

  event("set_member_role", group_id: :uuid, user_id: :uuid, role: :string)
  @impl true
  def handle_event("set_member_role", %{"group_id" => gid, "user_id" => uid} = params, socket),
    do: set_member_role(socket, gid, uid, params["role"])

  event("kick_member", "group-id": :uuid, "user-id": :uuid)
  @impl true
  def handle_event("kick_member", %{"group-id" => gid, "user-id" => uid}, socket) do
    run_member_action(socket, gid, uid, &Groups.kick_member/3, "User kicked", "Kick failed")
  end

  event("admin_groups_prev")
  @impl true
  def handle_event("admin_groups_prev", _params, socket) do
    page = max(1, (socket.assigns[:groups_page] || 1) - 1)
    {:noreply, socket |> assign(:groups_page, page) |> reload_groups()}
  end

  event("admin_groups_next")
  @impl true
  def handle_event("admin_groups_next", _params, socket) do
    page = (socket.assigns[:groups_page] || 1) + 1
    {:noreply, socket |> assign(:groups_page, page) |> reload_groups()}
  end

  event("admin_groups_page_size", size: :string)
  @impl true
  def handle_event("admin_groups_page_size", %{"size" => size}, socket) do
    socket =
      LiveHelpers.put_page_size(socket, size,
        min: 25,
        size_key: :groups_page_size,
        page_key: :groups_page
      )

    {:noreply, reload_groups(socket)}
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info({:group_created, _group}, socket), do: {:noreply, reload_groups(socket)}

  @impl true
  def handle_info({event, _payload, _hidden?}, socket)
      when event in [:group_updated, :group_deleted] do
    {:noreply, reload_groups(socket)}
  end

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  # One page of the open group's members: a group can hold every player, so
  # the modal never loads them all with their accounts.
  defp load_members(%{assigns: %{selected_group: %{id: group_id}}} = socket) do
    %{members_page: page, members_page_size: page_size} = socket.assigns
    count = Groups.count_group_members(group_id)

    assign(socket,
      members: Groups.get_group_members_paginated(group_id, page: page, page_size: page_size),
      members_count: count,
      members_total_pages: LiveHelpers.total_pages(count, page_size)
    )
  end

  # No group open (a stale tab, an event sent by hand): nothing to page.
  defp load_members(socket), do: socket

  # From the URL: the list, and the members panel it names.
  defp reload_view(socket) do
    socket = reload_groups(socket)

    case socket.assigns.members_of && Groups.get_group(socket.assigns.members_of) do
      nil -> assign(socket, members_of: nil, members: [])
      group -> socket |> assign(:selected_group, group) |> load_members()
    end
  end

  defp reload_groups(socket) do
    page = socket.assigns[:groups_page] || 1
    page_size = socket.assigns[:groups_page_size] || 25
    filters = socket.assigns[:filters] || %{}
    sort_by = socket.assigns[:sort_by] || SortKey.updated_at()

    groups =
      Groups.list_all_groups(filters,
        page: page,
        page_size: page_size,
        sort_by: sort_by
      )

    total_count = Groups.count_all_groups(filters)

    total_pages =
      LiveHelpers.total_pages(total_count, page_size)

    socket
    |> assign(:groups, groups)
    |> assign(:count, total_count)
    |> assign(:groups_total_pages, total_pages)
    |> assign(:groups_page, page)
    |> AdminSelection.keep(group_ids(groups))
  end

  defp group_ids(groups) when is_list(groups), do: Enum.map(groups, & &1.id)

  defp do_save_group(socket, group, params) do
    case Groups.admin_update_group(group, params) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Group updated")
         |> assign(:selected_group, nil)
         |> assign(:form, nil)
         |> reload_groups()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: FormName.group()))}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, LiveHelpers.failure_message("Failed to update group", reason))}
    end
  end

  # The Groups member commands authorise an acting group admin, and the console
  # has none of its own. Passing `creator_id` unconditionally would crash on a
  # group whose creator was deleted (nil id), fail with `:not_admin` once the
  # creator is demoted, and report "cannot kick self" when the target IS the
  # creator. Act as the creator while they are still an
  # admin, else as any other admin, and never as the target.
  defp run_member_action(socket, gid, uid, command, success, failure) do
    user_id = to_string(uid)

    Shared.with_record(socket, Groups.get_group(to_string(gid)), fn group ->
      case acting_admin_id(group, Groups.get_group_members(group.id), user_id) do
        nil ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "#{failure}: the group has no other admin to act as"
           )}

        admin_id ->
          case command.(admin_id, group.id, user_id) do
            {:ok, _} ->
              {:noreply,
               socket
               |> load_members()
               |> put_flash(:info, success)}

            {:error, reason} ->
              {:noreply, put_flash(socket, :error, "#{failure}: #{member_error(reason)}")}
          end
      end
    end)
  end

  defp set_member_role(socket, group_id, user_id, role) do
    case Groups.admin_set_member_role(group_id, user_id, role) do
      {:ok, _} ->
        {:noreply,
         socket |> load_members() |> put_flash(:info, "Role set to #{Roles.get(role).label}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Role not changed: #{member_error(reason)}")}
    end
  end

  defp acting_admin_id(group, members, target_id) do
    admins = for %{role: GroupRole.admin(), user_id: id} <- members, id != target_id, do: id

    if group.creator_id in admins, do: group.creator_id, else: List.first(admins)
  end

  defp member_error(:last_admin), do: "this is the group's last admin"
  defp member_error(:not_member), do: "the user is not a member of this group"
  defp member_error(:already_has_role), do: "the user has that role"
  defp member_error(:unknown_role), do: "there is no such role"
  defp member_error({:hook_rejected, reason}), do: "a hook refused: #{member_error(reason)}"
  defp member_error(reason) when is_binary(reason), do: reason
  defp member_error(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp member_error(reason), do: inspect(reason)
end
