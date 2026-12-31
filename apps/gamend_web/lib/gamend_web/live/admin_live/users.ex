defmodule GamendWeb.AdminLive.Users do
  use GamendWeb, :live_view

  alias GamendWeb.AdminSelection

  alias Gamend.Accounts
  alias Gamend.Accounts.LoginLockouts
  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias Gamend.Async
  alias Gamend.Bans
  alias GamendWeb.AdminLive.BanForm
  alias GamendWeb.AdminLive.Shared
  alias GamendWeb.LiveHelpers
  alias GamendWeb.Reports.PlayerKind

  require Gamend.Accounts.DeletedBy, as: DeletedBy
  require Gamend.Accounts.TokenContext, as: TokenContext
  require GamendWeb.FormName, as: FormName
  require Gamend.SortDirection, as: SortDirection
  require Gamend.SortKey, as: SortKey
  require GamendWeb.UrlParam, as: UrlParam
  require GamendWeb.CheckboxValue, as: CheckboxValue

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <div class="space-y-6">
        <.admin_header page="/admin/users" />

        <div class="card bg-base-200">
          <div class="card-body">
            <div class="flex flex-wrap items-center justify-between gap-4">
              <h2 class="card-title">Users ({@users_count})</h2>

              <div class="flex flex-wrap gap-2">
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
                <form
                  id="admin-user-search-form"
                  phx-change="search_users"
                  phx-no-unused-field
                  phx-submit="search_users"
                  class="flex items-center"
                >
                  <input
                    type="text"
                    name="q"
                    id="admin-user-search"
                    placeholder="Search by name, email, or any ID"
                    value={@search_query}
                    class="input input-sm w-full md:w-64"
                  />
                </form>
                <button phx-click="clear_search" class="btn btn-sm">
                  <.icon name="hero-x-mark-solid" class="size-4" /> Clear
                </button>
              </div>
            </div>

            <div class="mt-2 flex flex-wrap items-center gap-4">
              <div class="text-sm">Sort by:</div>
              <div class="flex flex-wrap items-center gap-2">
                <button
                  phx-click="sort_users"
                  phx-value-field={SortKey.inserted_at()}
                  class={[
                    "btn btn-xs",
                    if(@sort_field == SortKey.inserted_at(), do: "btn-primary", else: "btn-surface")
                  ]}
                >
                  Created
                  <%= if @sort_field == SortKey.inserted_at() do %>
                    {if(@sort_dir == "desc", do: "\u25BC", else: "\u25B2")}
                  <% end %>
                </button>
                <button
                  phx-click="sort_users"
                  phx-value-field={SortKey.updated_at()}
                  class={[
                    "btn btn-xs",
                    if(@sort_field == SortKey.updated_at(), do: "btn-primary", else: "btn-surface")
                  ]}
                >
                  Updated
                  <%= if @sort_field == SortKey.updated_at() do %>
                    {if(@sort_dir == "desc", do: "\u25BC", else: "\u25B2")}
                  <% end %>
                </button>
                <button
                  phx-click="sort_users"
                  phx-value-field={SortKey.last_seen_at()}
                  class={[
                    "btn btn-xs",
                    if(@sort_field == SortKey.last_seen_at(), do: "btn-primary", else: "btn-surface")
                  ]}
                >
                  Last Seen
                  <%= if @sort_field == SortKey.last_seen_at() do %>
                    {if(@sort_dir == "desc", do: "\u25BC", else: "\u25B2")}
                  <% end %>
                </button>
              </div>
            </div>

            <div class="mt-2 flex flex-wrap items-center gap-4">
              <div class="text-sm">Filter by auth provider:</div>
              <div class="flex flex-wrap items-center gap-3">
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="discord"
                    checked={"discord" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Discord</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="google"
                    checked={"google" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Google</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="apple"
                    checked={"apple" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Apple</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="facebook"
                    checked={"facebook" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Facebook</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="github"
                    checked={"github" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">GitHub</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="device"
                    checked={"device" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Device</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="steam"
                    checked={"steam" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Steam</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="email"
                    checked={"email" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Email (password)</span>
                </label>
                <span class="text-muted">|</span>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="online"
                    checked={"online" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Online</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="unactivated"
                    checked={"unactivated" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Unactivated</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="banned"
                    checked={"banned" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Banned</span>
                </label>
                <label class="label cursor-pointer">
                  <input
                    type="checkbox"
                    phx-click="toggle_provider"
                    phx-value-provider="unverified"
                    checked={"unverified" in @filters}
                    class="checkbox"
                  />
                  <span class="label-text ml-2">Unverified email</span>
                </label>
              </div>
            </div>
            <div class="overflow-x-auto">
              <table class="table table-zebra min-w-[72rem]">
                <thead>
                  <tr>
                    <th class="w-10">
                      <input
                        type="checkbox"
                        class="checkbox checkbox-sm"
                        phx-click="toggle_select_all"
                        checked={
                          @recent_users != [] && MapSet.size(@selected_ids) == length(@recent_users)
                        }
                      />
                    </th>
                    <th>ID</th>
                    <th>Online</th>
                    <th>Lobby ID</th>
                    <th>Email</th>
                    <th>Username</th>
                    <th>Display Name</th>
                    <th>Discord ID</th>
                    <th>Steam ID</th>
                    <th>Device ID</th>
                    <th>Profile</th>
                    <th>Apple ID</th>
                    <th>Google ID</th>
                    <th>Facebook ID</th>
                    <th>GitHub ID</th>
                    <th>Admin</th>
                    <th>Activated</th>
                    <th>Metadata</th>
                    <th>Confirmed</th>
                    <th>Last Seen</th>
                    <th>Created</th>
                    <th>Updated</th>
                    <th>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={user <- @recent_users}
                    id={"user-#{user.id}"}
                    phx-click="edit_user"
                    phx-value-id={user.id}
                    class={clickable_row()}
                  >
                    <td class="w-10">
                      <input
                        type="checkbox"
                        class="checkbox checkbox-sm"
                        phx-click="toggle_select"
                        phx-value-id={user.id}
                        checked={MapSet.member?(@selected_ids, user.id)}
                      />
                    </td>
                    <td>{user.id}</td>
                    <td>
                      <%= if user.is_online do %>
                        <span class="badge badge-success badge-sm">Online</span>
                      <% else %>
                        <span class="badge badge-ghost badge-sm">Offline</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.lobby_id do %>
                        {user.lobby_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <button
                        type="button"
                        phx-click="edit_user"
                        phx-value-id={user.id}
                        class="link link-hover text-left"
                      >
                        {user.email}
                      </button>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.username && user.username != "" do %>
                        {user.username}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="text-sm">
                      <div class="flex items-center gap-2">
                        <.user_avatar user={user} class="size-6 shrink-0" />
                        <%= if user.display_name && user.display_name != "" do %>
                          {user.display_name}
                        <% else %>
                          <span class="text-gray-500">-</span>
                        <% end %>
                      </div>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.discord_id do %>
                        {user.discord_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.steam_id do %>
                        {user.steam_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.device_id do %>
                        {user.device_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td>
                      <%= if user.profile_url do %>
                        <%!-- Our copy only: a provider's URL is never hotlinked,
                              not even here (`User.public_avatar_url/1`), and not
                              linked from the row, whose click opens the editor. --%>
                        <.user_avatar user={user} class="w-8 h-8" />
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.apple_id do %>
                        {user.apple_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.google_id do %>
                        {user.google_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.facebook_id do %>
                        {user.facebook_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="font-mono text-sm">
                      <%= if user.github_id do %>
                        {user.github_id}
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td>
                      <%= if user.is_admin do %>
                        <span class="badge badge-success badge-sm">Yes</span>
                      <% else %>
                        <span class="badge badge-neutral badge-sm">No</span>
                      <% end %>
                    </td>
                    <td>
                      <%= if user.is_activated do %>
                        <span class="badge badge-success badge-sm">Yes</span>
                      <% else %>
                        <span class="badge badge-error badge-sm">No</span>
                      <% end %>
                      <span
                        :if={user.deletion_scheduled_at}
                        class="badge badge-warning badge-sm"
                        title="Scheduled for deletion"
                      >
                        Deleting
                      </span>
                      <span
                        :if={Bans.banned?(:account, user.id)}
                        class="badge badge-error badge-sm"
                        title="The account is banned"
                      >
                        Banned
                      </span>
                    </td>
                    <td>
                      <%= if user.metadata && user.metadata != %{} do %>
                        <span class="badge badge-info badge-sm">Set</span>
                      <% else %>
                        <span class="badge badge-ghost badge-sm">Empty</span>
                      <% end %>
                    </td>
                    <td>
                      <%= if user.confirmed_at do %>
                        <span class="badge badge-success badge-sm">Yes</span>
                      <% else %>
                        <span class="badge badge-warning badge-sm">No</span>
                      <% end %>
                    </td>
                    <td class="text-sm">
                      <%= if user.last_seen_at do %>
                        <.timestamp at={user.last_seen_at} />
                      <% else %>
                        <span class="text-gray-500">-</span>
                      <% end %>
                    </td>
                    <td class="text-sm">
                      <.timestamp at={user.inserted_at} />
                    </td>
                    <td class="text-sm">
                      <.timestamp at={user.updated_at} />
                    </td>
                    <td>
                      <button
                        phx-click="delete_user"
                        phx-value-id={user.id}
                        data-confirm
                        class="btn btn-xs btn-outline btn-error"
                      >
                        <.icon name="hero-trash-solid" class="size-4" /> Delete
                      </button>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
            <div class="mt-4">
              <.pagination
                page={@users_page}
                total_pages={@users_total_pages}
                total_count={@users_count}
                page_size={@users_page_size}
                on_prev="admin_users_prev"
                on_next="admin_users_next"
                on_page_size="admin_users_page_size"
              />
            </div>
          </div>
        </div>
      </div>

      <%= if @selected_user do %>
        <div class="modal modal-open">
          <div class="modal-box max-w-2xl">
            <.pop_head title="Edit User" phx-click="cancel_edit" />

            <%!-- Per-user drill-downs into the aggregate admin views, pre-filtered. --%>
            <div class="flex flex-wrap gap-2 mt-1 mb-3">
              <.link
                navigate={~p"/admin/economy?user_id=#{@selected_user.id}"}
                class="btn btn-surface btn-xs"
              >
                Wallet &amp; Items
              </.link>
              <.link
                navigate={~p"/admin/kv?user_id=#{@selected_user.id}"}
                class="btn btn-surface btn-xs"
              >
                KV Data
              </.link>
              <.link
                navigate={~p"/admin/analytics/people?user=#{@selected_user.id}"}
                class="btn btn-surface btn-xs"
              >
                Activity
              </.link>
              <.link
                navigate={PlayerKind.reports_path(@selected_user.id)}
                class="btn btn-surface btn-xs"
              >
                Reports
              </.link>
              <.link
                navigate={~p"/admin/chat/reports?reported_user_id=#{@selected_user.id}"}
                class="btn btn-surface btn-xs"
              >
                Chat reports
              </.link>
            </div>

            <div
              :if={@selected_user.deletion_scheduled_at}
              id="admin-user-deletion-scheduled"
              role="alert"
              class="alert alert-warning mb-3 flex flex-wrap items-center justify-between gap-2"
            >
              <span>
                The player deleted this account. It is deleted
                <.timestamp at={@selected_user.deletion_scheduled_at} />.
              </span>
              <button
                type="button"
                id="admin-keep-account"
                phx-click="cancel_user_deletion"
                phx-value-id={@selected_user.id}
                class="btn btn-sm"
              >
                <.icon name="hero-check-solid" class="size-4" /> Keep account
              </button>
            </div>

            <div
              :if={@login_locked}
              id="admin-user-login-locked"
              role="alert"
              class="alert alert-warning mb-3 flex flex-wrap items-center justify-between gap-2"
            >
              <span>Password sign-in is locked after too many failed attempts.</span>
              <button
                type="button"
                id="admin-unlock-login"
                phx-click="unlock_login"
                phx-value-id={@selected_user.id}
                class="btn btn-sm"
              >
                <.icon name="hero-lock-open-solid" class="size-4" /> Unlock
              </button>
            </div>

            <.form for={@form} id="user-form" phx-submit="save_user">
              <%!-- Read-only: `User.admin_changeset/2` does not cast `email`, so an
                   edit here would be dropped while the flash says "updated". --%>
              <div class="form-control">
                <label class="label" for="admin-user-email">
                  <span class="label-text">Email</span>
                </label>
                <input
                  id="admin-user-email"
                  type="email"
                  value={@selected_user.email}
                  class="input input-bordered opacity-60"
                  disabled
                />
                <label class="label">
                  <span class="label-text-alt text-muted">
                    Only the player can change their email, from their account page
                  </span>
                </label>
              </div>
              <.input field={@form[:display_name]} type="text" label="Display name" />
              <div class="form-control">
                <label class="label cursor-pointer">
                  <span class="label-text">Admin</span>
                  <input
                    type="checkbox"
                    name="user[is_admin]"
                    class="checkbox"
                    checked={@selected_user.is_admin}
                  />
                </label>
              </div>
              <%!-- Activation is the approval gate for new accounts, and only that:
                    it keeps a player out only while approval is on. With it off
                    the box would read like a ban and do nothing, so its value is
                    carried as it is and the Ban section below is the way. --%>
              <%= if Accounts.require_account_activation?() do %>
                <div class="form-control">
                  <label class="label cursor-pointer">
                    <span class="label-text">Activated (approved to sign in)</span>
                    <input
                      type="checkbox"
                      name="user[is_activated]"
                      class="checkbox"
                      checked={@selected_user.is_activated}
                    />
                  </label>
                </div>
              <% else %>
                <input
                  :if={@selected_user.is_activated}
                  type="hidden"
                  name="user[is_activated]"
                  value="on"
                />
              <% end %>
              <div class="form-control">
                <label class="label">
                  <span class="label-text">Metadata (JSON)</span>
                  <textarea
                    name="user[metadata]"
                    class="textarea textarea-bordered"
                    rows="4"
                  ><%= Jason.encode!(@selected_user.metadata || %{}) %></textarea>
                </label>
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

            <%!-- Ban section (`Gamend.Bans`) --%>
            <div class="divider">Ban</div>
            <div id="admin-user-ban" class="space-y-2">
              <%= cond do %>
                <% @selected_user.is_admin -> %>
                  <p class="text-sm text-muted">An admin account cannot be banned.</p>
                <% @selected_ban -> %>
                  <div
                    role="alert"
                    class="alert alert-error flex flex-wrap items-center justify-between gap-2"
                  >
                    <span>
                      Banned
                      <%= if @selected_ban.expires_at do %>
                        · ends <.timestamp at={@selected_ban.expires_at} />
                      <% else %>
                        permanently
                      <% end %>
                      <span :if={@selected_ban.reason}>: {@selected_ban.reason}</span>
                    </span>
                    <button
                      type="button"
                      id="admin-lift-ban"
                      phx-click="lift_user_ban"
                      data-confirm
                      class="btn btn-sm"
                    >
                      <.icon name="hero-lock-open-solid" class="size-4" /> Lift ban
                    </button>
                  </div>
                <% true -> %>
                  <form
                    id="admin-user-ban-form"
                    phx-submit="ban_user"
                    phx-change="ban_form_change"
                    phx-no-unused-field
                    class="flex flex-wrap items-end gap-2"
                  >
                    <BanForm.fields form={@ban_form} />
                    <button type="submit" class="btn btn-warning btn-sm">
                      <.icon name="hero-no-symbol-solid" class="w-4 h-4" /> Ban
                    </button>
                  </form>
                  <p class="text-xs text-muted">
                    The player can still sign in, read and delete their account, and nothing else.
                  </p>
              <% end %>
              <p :if={@ban_error} class="text-error text-xs">{@ban_error}</p>
              <.link
                navigate={~p"/admin/bans?user_id=#{@selected_user.id}"}
                class="link link-primary text-xs"
              >
                Ban history →
              </.link>
            </div>

            <%!-- Sessions / Tokens section --%>
            <div class="divider">Sessions &amp; Tokens ({@tokens_count})</div>

            <%= if @user_tokens == [] do %>
              <p class="text-sm opacity-60">No tokens found.</p>
            <% else %>
              <div :if={session_count(@user_tokens) > 0} class="flex justify-end mb-2">
                <%!-- `revoke_all_user_sessions/1` deletes "session" tokens only;
                     login, confirm and change-email tokens stay. --%>
                <button
                  type="button"
                  phx-click="revoke_all_sessions"
                  phx-value-user-id={@selected_user.id}
                  data-confirm
                  class="btn btn-xs btn-outline btn-error"
                >
                  <.icon name="hero-no-symbol-solid" class="size-4" /> Revoke all sessions
                </button>
              </div>
              <div class="overflow-x-auto">
                <table id="user-tokens-table" class="table table-zebra table-xs">
                  <thead>
                    <tr>
                      <th>ID</th>
                      <th>Context</th>
                      <th>Created</th>
                      <th>Auth At</th>
                      <th>Sent To</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={token <- @shown_tokens} id={"token-#{token.id}"}>
                      <td class="font-mono text-xs">{token.id}</td>
                      <td>
                        <span class={[
                          "badge badge-xs",
                          token.context == TokenContext.session() && "badge-primary",
                          token.context == TokenContext.login() && "badge-accent",
                          token.context == "confirm" && "badge-info",
                          String.starts_with?(token.context || "", "change:") && "badge-warning"
                        ]}>
                          {token.context}
                        </span>
                      </td>
                      <td class="text-xs">
                        <.timestamp at={token.inserted_at} />
                      </td>
                      <td class="text-xs">
                        <%= if token.authenticated_at do %>
                          <.timestamp at={token.authenticated_at} />
                        <% else %>
                          <span class="opacity-40">-</span>
                        <% end %>
                      </td>
                      <td class="text-xs font-mono">
                        {token.sent_to || "-"}
                      </td>
                      <td>
                        <button
                          type="button"
                          phx-click="revoke_token"
                          phx-value-id={token.id}
                          data-confirm
                          class="btn btn-xs btn-ghost text-error"
                        >
                          <.icon name="hero-no-symbol-solid" class="size-4" /> Revoke
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
              <.pagination
                page={@tokens_page}
                total_pages={@tokens_total_pages}
                total_count={@tokens_count}
                on_prev="tokens_prev_page"
                on_next="tokens_next_page"
                class="mt-4"
              />
            <% end %>
          </div>
        </div>
      <% end %>
    </Layouts.app>
    """
  end

  use GamendWeb.UrlState,
    reload: :reload_users,
    keys: [
      users_page: [param: UrlParam.page()],
      users_page_size: [param: UrlParam.page_size()],
      search_query: [param: "q"],
      filters: [param: UrlParam.filter()],
      sort_field: [param: UrlParam.sort()],
      sort_dir: [param: "dir", in: [SortDirection.asc(), SortDirection.desc()]]
    ]

  @impl true
  def mount(_params, _session, socket) do
    # paginated admin users view (admins can see all users)
    page = 1
    page_size = 25
    sort_field = SortKey.inserted_at()
    sort_dir = SortDirection.desc()
    # `?filter=unactivated` (the dashboard's link) is read from the URL.
    initial_filters = []

    {users, total_count, total_pages} =
      load_users(
        page,
        page_size,
        "",
        initial_filters,
        sort_field,
        sort_dir
      )

    {:ok,
     socket
     |> assign(:users_count, total_count)
     |> assign(:recent_users, users)
     |> assign(:users_page, page)
     |> assign(:users_page_size, page_size)
     |> assign(:users_total_pages, total_pages)
     |> assign(:selected_user, nil)
     |> assign(:form, nil)
     |> assign_tokens([], 1)
     |> assign(:login_locked, false)
     |> assign(:selected_ban, nil)
     |> assign(:ban_form, BanForm.empty())
     |> assign(:ban_error, nil)
     |> assign(:search_query, "")
     |> assign(:filters, initial_filters)
     |> assign(:sort_field, sort_field)
     |> assign(:sort_dir, sort_dir)
     |> assign(:selected_ids, MapSet.new())}
  end

  event("edit_user", id: :uuid)
  @impl true
  def handle_event("edit_user", %{"id" => id}, socket) do
    Shared.with_record(socket, Accounts.get_user(id), fn user ->
      form = user |> User.admin_changeset(%{}) |> to_form(as: FormName.user())

      {:noreply,
       socket
       |> assign(:selected_user, user)
       |> assign(:form, form)
       |> assign_tokens(Accounts.list_user_tokens(user.id), 1)
       |> assign(:login_locked, login_locked?(user))
       |> assign(:selected_ban, Bans.account_ban(user.id))
       |> assign(:ban_form, BanForm.empty())
       |> assign(:ban_error, nil)}
    end)
  end

  event("ban_form_change")

  def handle_event("ban_form_change", params, socket) do
    {:noreply, assign(socket, :ban_form, Map.take(params, Map.keys(BanForm.empty())))}
  end

  event("ban_user")

  # No player open (a stale tab, an event sent by hand): nobody to act on.
  def handle_event(event, _params, %{assigns: %{selected_user: nil}} = socket)
      # literal-ok: event names, as in the handle_event/3 heads they guard
      when event in ~w(ban_user lift_user_ban revoke_token),
      do: {:noreply, socket}

  def handle_event("ban_user", params, socket) do
    user = socket.assigns.selected_user
    form = Map.take(params, Map.keys(BanForm.empty()))

    case BanForm.place(:account, user.id, form, Scope.user_id(socket.assigns.current_scope)) do
      {:ok, ban} ->
        {:noreply,
         socket
         |> assign(selected_ban: ban, ban_form: BanForm.empty(), ban_error: nil)
         |> put_flash(:info, "#{user_display(user)} is banned")}

      {:error, message} ->
        {:noreply, assign(socket, ban_form: form, ban_error: message)}
    end
  end

  event("lift_user_ban")

  def handle_event("lift_user_ban", _params, socket) do
    user = socket.assigns.selected_user

    case Bans.lift(:account, user.id, by: Scope.user_id(socket.assigns.current_scope)) do
      {:ok, _lifted} ->
        {:noreply,
         socket
         |> assign(:selected_ban, nil)
         |> put_flash(:info, "The ban on #{user_display(user)} is lifted")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, LiveHelpers.failure_message("Lift failed", reason))}
    end
  end

  event("cancel_user_deletion", id: :uuid)

  def handle_event("cancel_user_deletion", %{"id" => id}, socket) do
    Shared.with_record(socket, Accounts.get_user(id), fn user ->
      case Accounts.cancel_deletion(user) do
        {:ok, user} ->
          {:noreply,
           socket
           |> assign(:selected_user, user)
           |> put_flash(:info, "The account will not be deleted")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Failed")}
      end
    end)
  end

  event("unlock_login", id: :uuid)

  def handle_event("unlock_login", %{"id" => id}, socket) do
    Shared.with_record(socket, Accounts.get_user(id), fn user ->
      :ok = LoginLockouts.clear(user.email)

      {:noreply,
       socket
       |> assign(:login_locked, false)
       |> put_flash(:info, "Password sign-in unlocked")}
    end)
  end

  event("search_users", q: :string)
  # Search / filter handlers
  def handle_event("search_users", %{"q" => q}, socket) do
    page = 1
    page_size = socket.assigns[:users_page_size] || 25

    {users, total_count, total_pages} =
      load_users(
        page,
        page_size,
        q,
        socket.assigns[:filters],
        socket.assigns.sort_field,
        socket.assigns.sort_dir
      )

    {:noreply,
     socket
     |> assign(:search_query, q)
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("clear_search")

  def handle_event("clear_search", _params, socket) do
    page = 1
    page_size = socket.assigns[:users_page_size] || 25

    {users, total_count, total_pages} =
      load_users(page, page_size, "", [], socket.assigns.sort_field, socket.assigns.sort_dir)

    {:noreply,
     socket
     |> assign(:search_query, "")
     |> assign(:filters, [])
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("toggle_provider", provider: :string)

  def handle_event("toggle_provider", %{"provider" => provider}, socket) do
    filters = socket.assigns[:filters] || []

    filters =
      if provider in filters do
        List.delete(filters, provider)
      else
        [provider | filters]
      end

    page = 1
    page_size = socket.assigns[:users_page_size] || 25
    q = socket.assigns[:search_query] || ""

    {users, total_count, total_pages} =
      load_users(page, page_size, q, filters, socket.assigns.sort_field, socket.assigns.sort_dir)

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("sort_users", field: :string)

  def handle_event("sort_users", %{"field" => field}, socket) do
    current_field = socket.assigns[:sort_field] || SortKey.inserted_at()
    current_dir = socket.assigns[:sort_dir] || SortDirection.desc()

    # Toggle direction if same field, otherwise default to desc
    sort_dir =
      if field == current_field do
        if current_dir == SortDirection.desc(),
          do: SortDirection.asc(),
          else: SortDirection.desc()
      else
        SortDirection.desc()
      end

    page = 1
    page_size = socket.assigns[:users_page_size] || 25
    q = socket.assigns[:search_query] || ""
    filters = socket.assigns[:filters] || []

    {users, total_count, total_pages} = load_users(page, page_size, q, filters, field, sort_dir)

    {:noreply,
     socket
     |> assign(:sort_field, field)
     |> assign(:sort_dir, sort_dir)
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("cancel_edit")

  def handle_event("cancel_edit", _, socket) do
    {:noreply,
     socket
     |> assign(:selected_user, nil)
     |> assign(:form, nil)
     |> assign_tokens([], 1)
     |> assign(:login_locked, false)
     |> assign(:selected_ban, nil)
     |> assign(:ban_error, nil)}
  end

  event("tokens_prev_page")

  def handle_event("tokens_prev_page", _params, socket),
    do: {:noreply, turn_tokens(LiveHelpers.prev_page(socket, :tokens_page))}

  event("tokens_next_page")

  def handle_event("tokens_next_page", _params, socket),
    do: {:noreply, turn_tokens(LiveHelpers.next_page(socket, :tokens_page))}

  event("revoke_token", id: :uuid)

  def handle_event("revoke_token", %{"id" => id}, socket) do
    # Already gone (signed out, expired) is what revoking asks for.
    with %{} = token <- Accounts.get_user_token(id),
         do: Accounts.delete_user_token(token)

    user = socket.assigns.selected_user
    tokens = Accounts.list_user_tokens(user.id)

    {:noreply,
     socket
     |> assign_tokens(tokens, socket.assigns.tokens_page)
     |> put_flash(:info, "Token #{id} revoked")}
  end

  event("revoke_all_sessions", "user-id": :uuid)

  def handle_event("revoke_all_sessions", %{"user-id" => uid}, socket) do
    user_id = uid
    {count, _} = Accounts.revoke_all_user_sessions(user_id)
    tokens = Accounts.list_user_tokens(user_id)

    {:noreply,
     socket
     |> assign_tokens(tokens, socket.assigns.tokens_page)
     |> put_flash(
       :info,
       ngettext("Revoked %{count} session", "Revoked %{count} sessions", count)
     )}
  end

  event("save_user", user: {:schema, Gamend.Accounts.User})

  # Nothing open to save: a stale tab, or an event sent by hand.
  def handle_event("save_user", _params, %{assigns: %{selected_user: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("save_user", %{"user" => user_params}, socket) do
    # Text that is not a JSON object is refused rather than saved as %{}, which
    # would wipe the player's metadata behind a success flash.
    case decode_metadata(user_params["metadata"]) do
      {:ok, metadata} -> save_user(socket, Map.put(user_params, "metadata", metadata))
      :error -> {:noreply, put_flash(socket, :error, "Metadata must be a JSON object")}
    end
  end

  event("delete_user", id: :uuid)

  def handle_event("delete_user", %{"id" => id}, socket) do
    Shared.with_record(socket, Accounts.get_user(id), &delete_user(socket, &1))
  end

  event("admin_users_prev")
  @impl true
  def handle_event("admin_users_prev", _params, socket) do
    page = max(1, (socket.assigns[:users_page] || 1) - 1)
    page_size = socket.assigns[:users_page_size] || 25

    {users, total_count, total_pages} =
      load_users(
        page,
        page_size,
        socket.assigns[:search_query] || "",
        socket.assigns[:filters] || [],
        socket.assigns.sort_field,
        socket.assigns.sort_dir
      )

    {:noreply,
     socket
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("admin_users_next")

  def handle_event("admin_users_next", _params, socket) do
    page = (socket.assigns[:users_page] || 1) + 1
    page_size = socket.assigns[:users_page_size] || 25

    {users, total_count, total_pages} =
      load_users(
        page,
        page_size,
        socket.assigns[:search_query] || "",
        socket.assigns[:filters] || [],
        socket.assigns.sort_field,
        socket.assigns.sort_dir
      )

    {:noreply,
     socket
     |> assign(:users_page, page)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("admin_users_page_size", size: :string)

  def handle_event("admin_users_page_size", %{"size" => size}, socket) do
    page_size = Gamend.Limits.clamp_page_size(size, socket.assigns[:users_page_size] || 25)

    {users, total_count, total_pages} =
      load_users(
        1,
        page_size,
        socket.assigns[:search_query] || "",
        socket.assigns[:filters] || [],
        socket.assigns.sort_field,
        socket.assigns.sort_dir
      )

    {:noreply,
     socket
     |> assign(:users_page_size, page_size)
     |> assign(:users_page, 1)
     |> assign(:recent_users, users)
     |> assign(:users_count, total_count)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  event("toggle_select", id: :uuid)
  @impl true
  def handle_event("toggle_select", %{"id" => id}, socket),
    do: {:noreply, AdminSelection.toggle(socket, id, user_ids(socket.assigns.recent_users))}

  event("toggle_select_all")
  @impl true
  def handle_event("toggle_select_all", _params, socket),
    do: {:noreply, AdminSelection.toggle_all(socket, user_ids(socket.assigns.recent_users || []))}

  event("bulk_delete")
  @impl true
  def handle_event("bulk_delete", _params, socket) do
    ids = socket.assigns[:selected_ids] || MapSet.new()
    ids = MapSet.to_list(ids)

    {deleted, failed} =
      Enum.reduce(ids, {0, 0}, fn id, {d, f} ->
        case Accounts.get_user(id) do
          # Deleted since it was ticked: the outcome asked for.
          nil ->
            {d + 1, f}

          user ->
            case Accounts.delete_user(user, DeletedBy.admin()) do
              {:ok, _} -> {d + 1, f}
              {:error, _} -> {d, f + 1}
            end
        end
      end)

    page = socket.assigns[:users_page] || 1
    page_size = socket.assigns[:users_page_size] || 25
    q = socket.assigns[:search_query] || ""
    filters = socket.assigns[:filters] || []
    %{sort_field: sort_field, sort_dir: sort_dir} = socket.assigns

    {users, total_count, total_pages} =
      load_users(page, page_size, q, filters, sort_field, sort_dir)

    page2 = max(1, min(page, total_pages))

    {users, total_count, total_pages} =
      if page2 != page do
        load_users(page2, page_size, q, filters, sort_field, sort_dir)
      else
        {users, total_count, total_pages}
      end

    socket = assign(socket, :selected_ids, MapSet.new())

    socket =
      cond do
        failed == 0 ->
          put_flash(
            socket,
            :info,
            ngettext("Deleted %{count} user", "Deleted %{count} users", deleted)
          )

        deleted == 0 ->
          put_flash(socket, :error, "Failed to delete selected users")

        true ->
          put_flash(
            socket,
            :error,
            ngettext(
              "Deleted %{count} user; %{failed} failed",
              "Deleted %{count} users; %{failed} failed",
              deleted,
              failed: failed
            )
          )
      end

    {:noreply,
     socket
     |> assign(:users_count, total_count)
     |> assign(:recent_users, users)
     |> assign(:users_page, page2)
     |> assign(:users_total_pages, total_pages)
     |> AdminSelection.keep(user_ids(users))}
  end

  defp delete_user(socket, user) do
    case Accounts.delete_user(user, DeletedBy.admin()) do
      {:ok, _user} ->
        page = socket.assigns[:users_page] || 1
        page_size = socket.assigns[:users_page_size] || 25

        {users, total_count, total_pages} =
          load_users(
            page,
            page_size,
            socket.assigns[:search_query] || "",
            socket.assigns[:filters] || [],
            socket.assigns.sort_field,
            socket.assigns.sort_dir
          )

        # ensure current page is within range (if we deleted the last item on last page)
        page2 = max(1, min(page, total_pages))

        {users, total_count, total_pages} =
          if page2 != page do
            load_users(
              page2,
              page_size,
              socket.assigns[:search_query] || "",
              socket.assigns[:filters] || [],
              socket.assigns.sort_field,
              socket.assigns.sort_dir
            )
          else
            {users, total_count, total_pages}
          end

        {:noreply,
         socket
         |> put_flash(:info, "User deleted successfully")
         |> assign(:users_count, total_count)
         |> assign(:recent_users, users)
         |> assign(:users_page, page2)
         |> assign(:users_total_pages, total_pages)
         |> AdminSelection.keep(user_ids(users))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to delete user")}
    end
  end

  defp decode_metadata(nil), do: {:ok, %{}}

  defp decode_metadata(json) when is_binary(json) do
    case String.trim(json) do
      "" ->
        {:ok, %{}}

      trimmed ->
        case Jason.decode(trimmed) do
          {:ok, map} when is_map(map) -> {:ok, map}
          _ -> :error
        end
    end
  end

  defp save_user(socket, user_params) do
    user = socket.assigns.selected_user

    attrs =
      user_params
      |> Map.put(
        "confirmed_at",
        if(user_params["confirmed"] == CheckboxValue.on(),
          do: DateTime.utc_now(:second),
          else: nil
        )
      )
      |> Map.put("is_admin", user_params["is_admin"] == CheckboxValue.on())
      |> Map.put("is_activated", user_params["is_activated"] == CheckboxValue.on())

    case Accounts.update_user(user, attrs) do
      {:ok, updated_user} ->
        # Send activation email if the user was just activated
        if not user.is_activated and updated_user.is_activated do
          Async.run(fn ->
            Accounts.UserNotifier.deliver_account_activated(updated_user)
          end)
        end

        # re-fetch current page of users, keeping search, filters and sort
        page = socket.assigns[:users_page] || 1
        page_size = socket.assigns[:users_page_size] || 25

        {users, total_count, total_pages} =
          load_users(
            page,
            page_size,
            socket.assigns[:search_query] || "",
            socket.assigns[:filters] || [],
            socket.assigns.sort_field,
            socket.assigns.sort_dir
          )

        {:noreply,
         socket
         |> put_flash(:info, "User updated successfully")
         |> assign(:recent_users, users)
         |> assign(:users_count, total_count)
         |> assign(:users_total_pages, total_pages)
         |> assign(:selected_user, nil)
         |> assign(:form, nil)
         |> AdminSelection.keep(user_ids(users))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: FormName.user()))}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "That user no longer exists")}
    end
  end

  # The user's whole list stays, for the session count; a page of it is drawn.
  defp assign_tokens(socket, tokens, page) do
    shown = LiveHelpers.slice_page(tokens, page, 25)

    assign(socket,
      user_tokens: tokens,
      shown_tokens: shown.rows,
      tokens_count: shown.count,
      tokens_total_pages: shown.total_pages,
      tokens_page: shown.page
    )
  end

  defp turn_tokens(socket),
    do: assign_tokens(socket, socket.assigns.user_tokens, socket.assigns.tokens_page)

  defp session_count(tokens), do: Enum.count(tokens, &(&1.context == TokenContext.session()))

  defp login_locked?(%User{email: email}) when is_binary(email),
    do: LoginLockouts.check(email) != :ok

  defp login_locked?(_user), do: false

  # Delegates to Accounts.list_all_users/2 (the reusable, admin-scoped context
  # query) so search/filter/sort logic lives in one place, shared with anything
  # else that needs an admin user listing. The sort is passed on every call:
  # a default here re-sorted by Created while the button still showed the
  # admin's chosen column and arrow.
  # From the URL: the list as it says.
  defp reload_users(socket) do
    %{users_page: page, users_page_size: page_size, search_query: q, filters: filters} =
      socket.assigns

    {users, total_count, total_pages} =
      load_users(page, page_size, q, filters, socket.assigns.sort_field, socket.assigns.sort_dir)

    socket
    |> assign(:recent_users, users)
    |> assign(:users_count, total_count)
    |> assign(:users_total_pages, total_pages)
    |> AdminSelection.keep(user_ids(users))
  end

  defp load_users(page, page_size, search, filters, sort_field, sort_dir) do
    query_filters = %{search: search || "", facets: filters}
    opts = [page: page, page_size: page_size, sort_field: sort_field, sort_dir: sort_dir]

    users = Accounts.list_all_users(query_filters, opts)
    total_count = Accounts.count_list_all_users(query_filters)
    total_pages = LiveHelpers.total_pages(total_count, page_size)

    {users, total_count, total_pages}
  end

  defp user_ids(users) when is_list(users), do: Enum.map(users, & &1.id)
end
