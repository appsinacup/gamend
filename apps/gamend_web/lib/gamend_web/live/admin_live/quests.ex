defmodule GamendWeb.AdminLive.Quests do
  use GamendWeb, :live_view

  alias Gamend.Quests
  alias Gamend.Quests.Quest
  alias GamendWeb.AdminLive.Shared
  alias GamendWeb.LiveHelpers

  @resets Quest.resets()
  @statuses ~w(active completed claimed)

  require GamendWeb.FormName, as: FormName
  require GamendWeb.UrlParam, as: UrlParam

  @progress_filter_keys ~w(user_id quest_key status)

  use GamendWeb.UrlState,
    reload: :reload_view,
    keys: [
      :page,
      :page_size,
      :progress_page,
      :progress_page_size,
      category_filter: [param: UrlParam.category()],
      progress_filters: [keys: @progress_filter_keys]
    ]

  require Gamend.Quests.QuestReset, as: QuestReset
  require Gamend.Quests.QuestStatus, as: QuestStatus

  @impl true
  def mount(_params, _session, socket) do
    Quests.subscribe_quests()

    socket =
      socket
      |> assign(:page, 1)
      |> assign(:page_size, 25)
      |> assign(:category_filter, nil)
      |> assign(:selected_quest, nil)
      |> assign(:form, nil)
      |> assign(:grant_form, nil)
      |> assign(:progress_page, 1)
      |> assign(:progress_page_size, 25)
      |> assign(:progress_filters, %{"user_id" => "", "quest_key" => "", "status" => ""})
      |> assign(:progress_reload_scheduled, false)
      |> reload_quests()
      |> reload_progress()

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/quests" />

        <div class="card bg-base-200">
          <div class="card-body">
            <div class="flex flex-wrap items-center justify-between">
              <h2 class="card-title">Quests ({@count})</h2>
              <div class="flex flex-wrap gap-2">
                <%!-- LiveView only sends change events from inputs inside a form. --%>
                <form
                  id="quests-category-filter-form"
                  phx-change="filter_category"
                  phx-submit="filter_category"
                  phx-no-unused-field
                >
                  <input
                    type="text"
                    name="category"
                    value={@category_filter || ""}
                    placeholder="Filter by category"
                    class="input input-sm input-bordered"
                    phx-debounce="300"
                  />
                </form>
                <button phx-click="new_quest" class="btn btn-primary btn-sm">
                  <.icon name="hero-plus-solid" class="size-4" /> Create Quest
                </button>
              </div>
            </div>

            <div class="overflow-x-auto mt-4">
              <table class="table table-zebra w-full min-w-[56rem]">
                <thead>
                  <tr>
                    <th>Key</th>
                    <th>Title</th>
                    <th>Reset</th>
                    <th>Category</th>
                    <th>Objectives</th>
                    <th>Rewards</th>
                    <th>Active</th>
                    <th>Funnel (act/comp/claim)</th>
                    <th>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={q <- @quests}
                    id={"admin-quest-#{q.id}"}
                    class={clickable_row()}
                    phx-click="edit_quest"
                    phx-value-id={q.id}
                  >
                    <td class="font-mono text-sm">{q.key}</td>
                    <td class="text-sm">
                      <button
                        type="button"
                        phx-click="edit_quest"
                        phx-value-id={q.id}
                        class="link link-hover text-left"
                      >
                        {q.title}
                      </button>
                    </td>
                    <td class="text-sm">
                      <span class={["badge badge-sm", reset_badge(q.reset)]}>{reset_text(q)}</span>
                      <span :if={q.hidden} class="badge badge-warning badge-sm ml-1">hidden</span>
                      <span :if={q.auto_claim} class="badge badge-ghost badge-sm ml-1">auto</span>
                      <span :if={q.code_only} class="badge badge-accent badge-sm ml-1">code</span>
                      <span :if={q.prerequisite_quest_key} class="badge badge-ghost badge-sm ml-1">
                        chained
                      </span>
                      <span :if={q.starts_at || q.ends_at} class="badge badge-ghost badge-sm ml-1">
                        window
                      </span>
                    </td>
                    <td class="text-sm">{q.category}</td>
                    <td class="text-xs font-mono">{objectives_summary(q)}</td>
                    <td class="text-xs font-mono">{rewards_summary(q)}</td>
                    <td class="text-sm">
                      <%= if q.active do %>
                        <span class="badge badge-success badge-sm">Active</span>
                      <% else %>
                        <span class="badge badge-neutral badge-sm">Inactive</span>
                      <% end %>
                    </td>
                    <td class="text-xs font-mono">{funnel_summary(@funnels[q.key])}</td>
                    <td class="text-sm">
                      <div class="flex flex-wrap gap-1">
                        <button
                          :if={q.code_only}
                          id={"admin-quest-codes-#{q.id}"}
                          phx-click="open_codes"
                          phx-value-key={q.key}
                          class="btn btn-xs btn-outline btn-primary"
                        >
                          Codes
                        </button>
                        <button
                          phx-click="grant_form"
                          phx-value-id={q.id}
                          class="btn btn-xs btn-outline btn-success"
                        >
                          <.icon name="hero-check-badge-solid" class="size-4" /> Grant
                        </button>
                        <button
                          phx-click="delete_quest"
                          phx-value-id={q.id}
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

            <div class="mt-4">
              <.pagination
                page={@page}
                total_pages={@total_pages}
                total_count={@count}
                page_size={@page_size}
                on_prev="prev_page"
                on_next="next_page"
                on_page_size="page_size"
              />
            </div>
          </div>
        </div>

        <div class="card bg-base-200">
          <div class="card-body">
            <h2 class="card-title">User Progress ({@progress_count})</h2>

            <form
              id="progress-filter-form"
              phx-change="filter_progress"
              phx-no-unused-field
              class="flex flex-wrap gap-2 mt-2"
            >
              <input
                type="text"
                name="user_id"
                value={@progress_filters["user_id"]}
                placeholder="User (id or name)"
                class="input input-sm input-bordered"
                phx-debounce="300"
              />
              <input
                type="text"
                name="quest_key"
                value={@progress_filters["quest_key"]}
                placeholder="Quest key"
                class="input input-sm input-bordered"
                phx-debounce="300"
              />
              <select class="select select-sm" name="status">
                <option value="">Any status</option>
                <option :for={s <- @statuses} value={s} selected={@progress_filters["status"] == s}>
                  {s}
                </option>
              </select>
            </form>

            <div class="overflow-x-auto mt-4">
              <table class="table table-zebra w-full min-w-[56rem]">
                <thead>
                  <tr>
                    <th>User</th>
                    <th>Quest</th>
                    <th>Period</th>
                    <th>Progress</th>
                    <th>Status</th>
                    <th>Updated</th>
                    <th>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={p <- @progress_rows} id={"admin-qp-#{p.id}"}>
                    <td class="text-sm">
                      <.player_card
                        user={p.user}
                        name={to_string(progress_user_name(p))}
                        subtitle={nil}
                        size="sm"
                      />
                    </td>
                    <td class="font-mono text-sm">{p.quest_key}</td>
                    <td class="font-mono text-sm">{p.period_key}</td>
                    <td class="text-xs font-mono">{Jason.encode!(p.objective_progress)}</td>
                    <td class="text-sm">
                      <span class={["badge badge-sm", status_badge(p.status)]}>{p.status}</span>
                    </td>
                    <td class="text-sm">
                      <.timestamp at={p.updated_at} />
                    </td>
                    <td class="text-sm">
                      <div class="flex flex-wrap gap-1">
                        <button
                          :if={p.status == QuestStatus.active()}
                          phx-click="force_complete"
                          phx-value-user={p.user_id}
                          phx-value-key={p.quest_key}
                          class="btn btn-xs btn-outline btn-success"
                        >
                          <.icon name="hero-check-solid" class="size-4" /> Force complete
                        </button>
                        <button
                          :if={p.status == "completed"}
                          phx-click="force_claim"
                          phx-value-user={p.user_id}
                          phx-value-key={p.quest_key}
                          class="btn btn-xs btn-outline btn-success"
                        >
                          <.icon name="hero-gift-solid" class="size-4" /> Force claim
                        </button>
                        <button
                          phx-click="reset_progress"
                          phx-value-user={p.user_id}
                          phx-value-key={p.quest_key}
                          data-confirm
                          class="btn btn-xs btn-outline btn-error"
                        >
                          <.icon name="hero-arrow-uturn-left-solid" class="size-4" /> Reset
                        </button>
                      </div>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <div class="mt-4">
              <.pagination
                page={@progress_page}
                total_pages={@progress_total_pages}
                total_count={@progress_count}
                page_size={@progress_page_size}
                on_prev="progress_prev_page"
                on_next="progress_next_page"
                on_page_size="progress_page_size"
              />
            </div>
          </div>
        </div>
      </div>

      <%!-- Create/Edit Quest Modal --%>
      <%= if @form do %>
        <div class="modal modal-open">
          <div class="modal-box max-w-2xl">
            <.pop_head
              title={if @selected_quest, do: "Edit Quest", else: "Create Quest"}
              phx-click="cancel_edit"
            />

            <.form for={@form} id="quest-form" phx-submit="save_quest">
              <%= if is_nil(@selected_quest) do %>
                <.input field={@form[:key]} type="text" label="Key (unique slug, e.g. daily_win_3)" />
              <% else %>
                <div class="form-control">
                  <label class="label"><span class="label-text">Key</span></label>
                  <input
                    type="text"
                    value={@selected_quest.key}
                    class="input input-bordered opacity-60"
                    disabled
                  />
                  <label class="label">
                    <span class="label-text-alt text-muted">
                      Key cannot be changed after creation
                    </span>
                  </label>
                </div>
              <% end %>
              <.input field={@form[:title]} type="text" label="Title" />
              <.input field={@form[:description]} type="textarea" label="Description" />
              <.input field={@form[:icon_url]} type="text" label="Icon URL (optional)" />
              <.input
                field={@form[:reset]}
                type="select"
                label="Reset cycle"
                options={Enum.map(@resets, &{&1, &1})}
              />
              <.input
                field={@form[:reset_interval_days]}
                type="number"
                label="Reset interval in days (only for reset: interval — biweekly = 14)"
              />
              <.input
                field={@form[:category]}
                type="text"
                label="Category (free-form label for your UI)"
              />
              <.input
                field={@form[:group_key]}
                type="text"
                label="Group key (quests sharing it list as one entry, optional)"
              />
              <.input
                field={@form[:group_title]}
                type="text"
                label="Group title (what the collapsed entry is called)"
              />

              <div class="form-control">
                <label class="label">
                  <span class="label-text">Objectives (JSON list: event, target, params)</span>
                </label>
                <textarea
                  name="objectives_json"
                  class="textarea textarea-bordered font-mono"
                  rows="3"
                ><%= @objectives_json %></textarea>
              </div>

              <div class="form-control">
                <label class="label">
                  <span class="label-text">Rewards (JSON list: type, code, amount)</span>
                </label>
                <textarea
                  name="rewards_json"
                  class="textarea textarea-bordered font-mono"
                  rows="2"
                ><%= @rewards_json %></textarea>
              </div>

              <.input
                field={@form[:prerequisite_quest_key]}
                type="text"
                label="Prerequisite quest key (chains, optional)"
              />
              <.input
                field={@form[:starts_at]}
                type="utc-datetime-local"
                label="Starts at (event window)"
              />
              <.input
                field={@form[:ends_at]}
                type="utc-datetime-local"
                label="Ends at (event window)"
              />
              <.input field={@form[:sort_order]} type="number" label="Sort Order" />
              <.input
                field={@form[:hidden]}
                type="checkbox"
                label="Hidden (listed as ??? until completed)"
              />
              <.input
                field={@form[:auto_claim]}
                type="checkbox"
                label="Auto-claim rewards on completion"
              />
              <.input
                field={@form[:code_only]}
                type="checkbox"
                label="Only by code (objectives are dropped; reset must be never; no group or prerequisite)"
              />
              <.input field={@form[:active]} type="checkbox" label="Active" />

              <div class="form-control">
                <label class="label"><span class="label-text">Metadata (JSON)</span></label>
                <textarea
                  name="quest[metadata]"
                  class="textarea textarea-bordered"
                  rows="3"
                ><%= Jason.encode!((@selected_quest && @selected_quest.metadata) || %{}) %></textarea>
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

      <%!-- Grant Quest Modal --%>
      <%= if @grant_form do %>
        <div class="modal modal-open">
          <div class="modal-box">
            <.pop_head
              title={"Grant: #{@selected_quest && @selected_quest.title}"}
              phx-click="cancel_grant"
            />
            <p class="text-sm text-muted mt-1">
              Force-completes every objective for the current period (auto-claim quests pay out immediately).
            </p>

            <.form for={@grant_form} id="grant-form" phx-submit="grant_quest">
              <.input field={@grant_form[:user_id]} type="text" label="User ID" />

              <div class="modal-action">
                <button type="button" phx-click="cancel_grant" class="btn">
                  <.icon name="hero-x-mark-solid" class="size-5" /> Cancel
                </button>
                <button type="submit" class="btn btn-success">
                  <.icon name="hero-check-badge-solid" class="size-5" /> Grant
                </button>
              </div>
            </.form>
          </div>
        </div>
      <% end %>
    </Layouts.app>
    """
  end

  # ---------------------------------------------------------------------------
  # Event Handlers — definitions
  # ---------------------------------------------------------------------------

  event("filter_category", category: :string)
  @impl true
  def handle_event("filter_category", %{"category" => category}, socket) do
    {:noreply,
     socket
     |> assign(:category_filter, if(category == "", do: nil, else: category))
     |> assign(:page, 1)
     |> reload_quests()}
  end

  event("prev_page")

  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> reload_quests()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> reload_quests()}

  event("page_size", size: :string)

  def handle_event("page_size", %{"size" => size}, socket),
    do: {:noreply, socket |> LiveHelpers.put_page_size(size) |> reload_quests()}

  event("new_quest")

  def handle_event("new_quest", _, socket) do
    changeset = Quests.change_quest(%Quest{})

    {:noreply,
     socket
     |> assign(:selected_quest, nil)
     |> assign(:objectives_json, ~s([{"event": "example_event", "target": 1, "params": {}}]))
     |> assign(:rewards_json, "[]")
     |> assign(:form, to_form(changeset, as: FormName.quest()))}
  end

  event("edit_quest", id: :uuid)

  def handle_event("edit_quest", %{"id" => id}, socket) do
    Shared.with_record(socket, Quests.get_quest(id), fn quest ->
      {:noreply,
       socket
       |> assign(:selected_quest, quest)
       |> assign(:objectives_json, Jason.encode!(quest.objectives))
       |> assign(:rewards_json, Jason.encode!(quest.rewards))
       |> assign(:form, to_form(Quests.change_quest(quest), as: FormName.quest()))}
    end)
  end

  event("cancel_edit")

  def handle_event("cancel_edit", _, socket) do
    {:noreply,
     socket
     |> assign(:selected_quest, nil)
     |> assign(:form, nil)}
  end

  event("save_quest", quest: {:schema, Gamend.Quests.Quest})

  # No form open (a stale tab, an event sent by hand): nothing to save.
  def handle_event("save_quest", _params, %{assigns: %{form: nil}} = socket),
    do: {:noreply, socket}

  # The textareas hold JSON. Text that is not what the field takes is refused,
  # not dropped behind a "Quest updated" flash.
  def handle_event("save_quest", %{"quest" => params} = all_params, socket) do
    # literal-ok: the form fields' names
    with {_, {:ok, params}} <- {:metadata, GamendWeb.JsonField.put_parsed(params, "metadata")},
         {_, {:ok, params}} <-
           {:objectives, put_json_list(params, all_params, "objectives_json", "objectives")},
         {_, {:ok, params}} <-
           {:rewards, put_json_list(params, all_params, "rewards_json", "rewards")} do
      save_quest(socket, drop_objectives_if_code_only(params))
    else
      {:metadata, :error} ->
        {:noreply, put_flash(socket, :error, "Metadata must be a JSON object")}

      {:objectives, :error} ->
        {:noreply, put_flash(socket, :error, "Objectives must be a JSON list")}

      {:rewards, :error} ->
        {:noreply, put_flash(socket, :error, "Rewards must be a JSON list")}
    end
  end

  event("delete_quest", id: :uuid)

  def handle_event("delete_quest", %{"id" => id}, socket) do
    case Quests.get_quest(id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Quest not found")}

      quest ->
        case Quests.delete_quest(quest) do
          {:ok, _} ->
            {:noreply,
             socket
             |> put_flash(:info, "Quest deleted")
             |> reload_quests()
             |> reload_progress()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Failed to delete quest")}
        end
    end
  end

  event("open_codes", key: :string)

  def handle_event("open_codes", %{"key" => key}, socket) do
    {:noreply, push_navigate(socket, to: ~p"/admin/quests/#{key}/codes")}
  end

  event("grant_form", id: :uuid)

  def handle_event("grant_form", %{"id" => id}, socket) do
    Shared.with_record(socket, Quests.get_quest(id), fn quest ->
      {:noreply,
       socket
       |> assign(:selected_quest, quest)
       |> assign(:grant_form, to_form(%{"user_id" => ""}, as: FormName.grant()))}
    end)
  end

  event("cancel_grant")

  def handle_event("cancel_grant", _, socket) do
    {:noreply,
     socket
     |> assign(:grant_form, nil)
     |> assign(:selected_quest, nil)}
  end

  event("grant_quest", grant: [user_id: :string])

  def handle_event("grant_quest", %{"grant" => %{"user_id" => user_id_str}}, socket) do
    quest = socket.assigns.selected_quest

    case Ecto.UUID.cast(user_id_str) do
      {:ok, user_id} ->
        case Quests.admin_complete(user_id, quest.key) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:grant_form, nil)
             |> assign(:selected_quest, nil)
             |> put_flash(:info, "Quest granted to user #{user_id}")
             |> reload_progress()}

          {:error, :already_completed} ->
            {:noreply, put_flash(socket, :error, "User already completed this quest")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Failed to grant quest")}
        end

      :error ->
        {:noreply, put_flash(socket, :error, "Invalid user ID")}
    end
  end

  # ---------------------------------------------------------------------------
  # Event Handlers — progress
  # ---------------------------------------------------------------------------

  event("filter_progress")

  def handle_event("filter_progress", params, socket) do
    filters = Map.take(params, ["user_id", "quest_key", "status"])

    {:noreply,
     socket
     |> assign(:progress_filters, Map.merge(socket.assigns.progress_filters, filters))
     |> assign(:progress_page, 1)
     |> reload_progress()}
  end

  event("progress_prev_page")

  def handle_event("progress_prev_page", _, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:progress_page) |> reload_progress()}

  event("progress_next_page")

  def handle_event("progress_next_page", _, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:progress_page) |> reload_progress()}

  event("progress_page_size", size: :string)

  def handle_event("progress_page_size", %{"size" => size}, socket),
    do:
      {:noreply,
       socket
       |> LiveHelpers.put_page_size(size, size_key: :progress_page_size, page_key: :progress_page)
       |> reload_progress()}

  event("force_complete", key: :string, user: :string)

  def handle_event("force_complete", %{"user" => user_id, "key" => key}, socket) do
    case Quests.admin_complete(user_id, key) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Quest completed") |> reload_progress()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}
    end
  end

  event("force_claim", key: :string, user: :string)

  def handle_event("force_claim", %{"user" => user_id, "key" => key}, socket) do
    case Quests.admin_claim(user_id, key) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Quest claimed") |> reload_progress()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}
    end
  end

  event("reset_progress", key: :string, user: :string)

  def handle_event("reset_progress", %{"user" => user_id, "key" => key}, socket) do
    case Quests.admin_reset(user_id, key) do
      {:ok, :not_found} ->
        {:noreply, put_flash(socket, :error, "No current-period progress to reset")}

      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Progress reset") |> reload_progress()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}
    end
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info({:quests_changed}, socket) do
    {:noreply, reload_quests(socket)}
  end

  # Completion/claim events arrive once per player action across the whole
  # game — coalesce them so a busy hour can't turn the page into a reload loop.
  def handle_info({event, _user_id, _payload}, socket)
      when event in [:quest_progress, :quest_completed, :quest_claimed] do
    {:noreply, schedule_progress_reload(socket)}
  end

  def handle_info(:reload_progress_now, socket) do
    {:noreply,
     socket
     |> assign(:progress_reload_scheduled, false)
     |> reload_progress()}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp schedule_progress_reload(socket) do
    if socket.assigns[:progress_reload_scheduled] do
      socket
    else
      Process.send_after(self(), :reload_progress_now, 1_000)
      assign(socket, :progress_reload_scheduled, true)
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp reload_view(socket), do: socket |> reload_quests() |> reload_progress()

  defp reload_quests(socket) do
    page = socket.assigns[:page] || 1
    page_size = socket.assigns[:page_size] || 25
    category = socket.assigns[:category_filter]

    quests = Quests.list_quests(page: page, page_size: page_size, category: category)
    count = Quests.count_quests(category: category)
    total_pages = LiveHelpers.total_pages(count, page_size)
    funnels = quests |> Enum.map(& &1.key) |> Quests.funnels()

    socket
    |> assign(:resets, @resets)
    |> assign(:statuses, @statuses)
    |> assign(:quests, quests)
    |> assign(:funnels, funnels)
    |> assign(:count, count)
    |> assign(:total_pages, max(total_pages, 1))
  end

  defp reload_progress(socket) do
    page = socket.assigns[:progress_page] || 1
    page_size = socket.assigns[:progress_page_size] || 25
    filters = socket.assigns[:progress_filters] || %{}

    opts = [
      page: page,
      page_size: page_size,
      user_id: Gamend.Parse.blank_to_nil(filters["user_id"]),
      quest_key: Gamend.Parse.blank_to_nil(filters["quest_key"]),
      status: Gamend.Parse.blank_to_nil(filters["status"])
    ]

    rows = Quests.list_progress(opts)
    count = Quests.count_progress(opts)
    total_pages = LiveHelpers.total_pages(count, page_size)

    socket
    |> assign(:progress_rows, rows)
    |> assign(:progress_count, count)
    |> assign(:progress_total_pages, max(total_pages, 1))
  end

  defp progress_user_name(progress) do
    case progress.user do
      %{username: username, display_name: display_name} ->
        display_name || username || progress.user_id

      _ ->
        progress.user_id
    end
  end

  defp objectives_summary(quest) do
    Enum.map_join(quest.objectives, ", ", fn o -> "#{o.event}×#{o.target}" end)
  end

  defp rewards_summary(%Quest{rewards: []}), do: "-"

  defp rewards_summary(quest) do
    Enum.map_join(quest.rewards, ", ", fn r -> "#{r.amount} #{r.code}" end)
  end

  defp funnel_summary(nil), do: "0/0/0"

  defp funnel_summary(funnel) do
    "#{Map.get(funnel, "active", 0)}/#{Map.get(funnel, "completed", 0)}/#{Map.get(funnel, "claimed", 0)}"
  end

  defp reset_badge(reset) do
    case reset do
      QuestReset.never() -> "badge-primary"
      QuestReset.daily() -> "badge-info"
      QuestReset.weekly() -> "badge-accent"
      QuestReset.monthly() -> "badge-secondary"
      QuestReset.interval() -> "badge-warning"
      _ -> "badge-ghost"
    end
  end

  defp reset_text(%{reset: QuestReset.interval(), reset_interval_days: days}),
    do: "every #{days}d"

  defp reset_text(%{reset: reset}), do: reset

  defp status_badge(status) do
    case status do
      QuestStatus.active() -> "badge-info"
      QuestStatus.completed() -> "badge-success"
      QuestStatus.claimed() -> "badge-neutral"
      _ -> "badge-ghost"
    end
  end

  defp save_quest(socket, params) do
    result =
      if socket.assigns.selected_quest do
        Quests.update_quest(socket.assigns.selected_quest, params)
      else
        Quests.create_quest(params)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:form, nil)
         |> assign(:selected_quest, nil)
         |> put_flash(
           :info,
           if(socket.assigns.selected_quest, do: "Quest updated", else: "Quest created")
         )
         |> reload_quests()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: FormName.quest()))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to save quest: #{inspect(reason)}")}
    end
  end

  # The form starts with an example objective, which a code-only quest refuses.
  defp drop_objectives_if_code_only(%{"code_only" => "true"} = params),
    do: Map.put(params, "objectives", [])

  defp drop_objectives_if_code_only(params), do: params

  defp decode_list(""), do: {:ok, []}
  defp decode_list(text), do: Jason.decode(text)

  # The form's `source_key` text as the quest's list: blank is `[]`, a field
  # the form did not send leaves the quest's own.
  defp put_json_list(params, all_params, source_key, target_key) do
    with text when is_binary(text) <- Map.get(all_params, source_key),
         {:ok, list} when is_list(list) <- decode_list(String.trim(text)) do
      {:ok, Map.put(params, target_key, list)}
    else
      nil -> {:ok, params}
      _not_a_list -> :error
    end
  end
end
