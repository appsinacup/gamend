defmodule GamendWeb.AdminLive.Economy do
  @moduledoc """
  Admin view over the virtual economy: grant/spend against any wallet, and
  browse wallets and the ledger.
  """
  use GamendWeb, :live_view

  alias Gamend.Economy
  alias Gamend.Inventory
  alias GamendWeb.AdminLive.Shared
  alias GamendWeb.LiveHelpers

  require GamendWeb.UrlParam, as: UrlParam

  use GamendWeb.UrlState,
    reload: :reload,
    drop: [UrlParam.user_id()],
    keys: [
      :page,
      :page_size,
      :items_page,
      :ledger_page,
      user_filter: [param: UrlParam.user()],
      currency_filter: [param: UrlParam.currency()]
    ]

  @side_page_size 20

  @impl true
  def mount(params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Admin · Economy")
      |> assign(:page, 1)
      |> assign(:page_size, 25)
      |> assign(:items_page, 1)
      |> assign(:ledger_page, 1)
      |> assign(:user_filter, "")
      |> assign(:currency_filter, "")
      |> assign(:form, %{"user_id" => "", "currency" => "", "amount" => "", "reason" => ""})
      |> assign(:item_form, %{"user_id" => "", "item" => "", "quantity" => ""})
      |> GamendWeb.UrlState.from_url(params)
      |> reload()

    {:ok, socket}
  end

  # Deep-link from the user admin page: `?user_id=` pre-filters the wallet/ledger/
  # inventory lists to one user and pre-fills the grant/spend forms with them.
  @impl true
  def handle_params(%{"user_id" => user_id}, _uri, socket) when is_binary(user_id) do
    trimmed = String.trim(user_id)

    if trimmed == "" do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> assign(:user_filter, trimmed)
       |> first_pages()
       |> assign(:form, Map.put(socket.assigns.form, "user_id", trimmed))
       |> assign(:item_form, Map.put(socket.assigns.item_form, "user_id", trimmed))
       |> reload()}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  event("filter")
  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> Shared.put_filters(params,
       user_filter: UrlParam.user_id(),
       currency_filter: UrlParam.currency()
     )
     |> first_pages()
     |> reload()}
  end

  event("form_change")

  def handle_event("form_change", params, socket) do
    {:noreply, assign(socket, :form, Map.take(params, ~w(user_id currency amount reason)))}
  end

  event("item_form_change")

  def handle_event("item_form_change", params, socket) do
    {:noreply, assign(socket, :item_form, Map.take(params, ~w(user_id item quantity)))}
  end

  def handle_event(op, _params, socket) when op in ~w(grant_item consume_item) do
    f = socket.assigns.item_form

    socket =
      with {qty, ""} <- Integer.parse(String.trim(f["quantity"] || "")),
           true <- qty > 0 and f["user_id"] not in [nil, ""] and f["item"] not in [nil, ""],
           {:ok, quantity} <-
             apply(Inventory, String.to_existing_atom(op), [f["user_id"], f["item"], qty, []]) do
        put_flash(
          socket,
          :info,
          "#{done_label(op)} #{qty} #{f["item"]}; quantity now #{quantity}"
        )
      else
        {:error, reason} -> put_flash(socket, :error, failure(reason))
        _ -> put_flash(socket, :error, "Enter a user ID, an item and a positive quantity")
      end

    {:noreply, reload(socket)}
  end

  event("prev_page")

  def handle_event("prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page() |> reload()}

  event("next_page")

  def handle_event("next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page() |> reload()}

  event("page_size", size: :string)

  def handle_event("page_size", %{"size" => size}, socket),
    do: {:noreply, socket |> LiveHelpers.put_page_size(size) |> reload()}

  event("items_prev_page")

  def handle_event("items_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:items_page) |> reload()}

  event("items_next_page")

  def handle_event("items_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:items_page) |> reload()}

  event("ledger_prev_page")

  def handle_event("ledger_prev_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:ledger_page) |> reload()}

  event("ledger_next_page")

  def handle_event("ledger_next_page", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:ledger_page) |> reload()}

  event("refresh")
  def handle_event("refresh", _params, socket), do: {:noreply, reload(socket)}

  def handle_event(op, _params, socket) when op in ~w(grant spend) do
    f = socket.assigns.form

    socket =
      with {amount, ""} <- Integer.parse(String.trim(f["amount"] || "")),
           true <- amount > 0 and f["user_id"] not in [nil, ""] and f["currency"] not in [nil, ""],
           {:ok, balance} <-
             apply(Economy, String.to_existing_atom(op), [
               f["user_id"],
               f["currency"],
               amount,
               [reason: blank(f["reason"]) || "admin_#{op}"]
             ]) do
        put_flash(
          socket,
          :info,
          "#{done_label(op)} #{amount} #{f["currency"]}; balance now #{balance}"
        )
      else
        {:error, reason} -> put_flash(socket, :error, failure(reason))
        _ -> put_flash(socket, :error, "Enter a user ID, a currency and a positive amount")
      end

    {:noreply, reload(socket)}
  end

  # ── data ──────────────────────────────────────────────────────────────────

  defp first_pages(socket), do: assign(socket, page: 1, items_page: 1, ledger_page: 1)

  defp reload(socket) do
    filters = [
      user_id: blank(socket.assigns.user_filter),
      currency: blank(socket.assigns.currency_filter),
      page: socket.assigns.page,
      page_size: socket.assigns.page_size
    ]

    total = Economy.count_wallets(filters)

    socket
    |> assign(:wallets, Economy.list_wallets(filters))
    |> assign(:count, total)
    |> assign(:total_pages, LiveHelpers.total_pages(total, socket.assigns.page_size))
    |> load_ledger(Keyword.take(filters, [:user_id, :currency]))
    |> load_items(Keyword.take(filters, [:user_id]))
  end

  defp load_ledger(socket, filters) do
    count = Economy.count_ledger(filters)
    total_pages = LiveHelpers.total_pages(count, @side_page_size)
    page = LiveHelpers.clamp_page(socket.assigns.ledger_page, total_pages)

    assign(socket,
      ledger: Economy.list_ledger(filters ++ [page: page, page_size: @side_page_size]),
      ledger_count: count,
      ledger_total_pages: total_pages,
      ledger_page: page
    )
  end

  defp load_items(socket, filters) do
    count = Inventory.count_items(filters)
    total_pages = LiveHelpers.total_pages(count, @side_page_size)
    page = LiveHelpers.clamp_page(socket.assigns.items_page, total_pages)

    assign(socket,
      items: Inventory.list_items(filters ++ [page: page, page_size: @side_page_size]),
      items_count: count,
      items_total_pages: total_pages,
      items_page: page
    )
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(v), do: v

  # One flash shape for the wallet and inventory forms, which had drifted
  # ("Grant: gold → 150" beside "grant_item: potion → 5").
  defp done_label(op) when op in ~w(grant grant_item), do: "Granted"
  defp done_label("spend"), do: "Spent"
  defp done_label("consume_item"), do: "Consumed"

  # ── render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} current_path={assigns[:current_path]}>
      <.admin_header page="/admin/economy" />

      <div class="card bg-base-200 mb-4">
        <div class="card-body">
          <div class="flex flex-wrap items-center justify-between gap-2">
            <h2 class="card-title">Economy · grant / spend</h2>
            <button phx-click="refresh" class="btn btn-ghost btn-sm">
              <.icon name="hero-arrow-path-solid" class="size-4" /> Refresh
            </button>
          </div>
          <form
            phx-change="form_change"
            phx-no-unused-field
            id="economy-form"
            class="flex flex-wrap items-end gap-2 mt-2"
          >
            <input
              type="text"
              name="user_id"
              value={@form["user_id"]}
              placeholder="user ID"
              class="input input-sm input-bordered font-mono w-72"
            />
            <input
              type="text"
              name="currency"
              value={@form["currency"]}
              placeholder="currency (e.g. gold)"
              class="input input-sm input-bordered font-mono w-40"
            />
            <input
              type="number"
              name="amount"
              value={@form["amount"]}
              min="1"
              placeholder="amount"
              class="input input-sm input-bordered w-28"
            />
            <input
              type="text"
              name="reason"
              value={@form["reason"]}
              placeholder="reason (optional)"
              class="input input-sm input-bordered w-48"
            />
            <button type="button" phx-click="grant" class="btn btn-primary btn-sm">
              <.icon name="hero-check-badge-solid" class="size-4" /> Grant
            </button>
            <button type="button" phx-click="spend" class="btn btn-surface btn-sm">
              <.icon name="hero-minus-circle-solid" class="size-4" /> Spend
            </button>
          </form>
        </div>
      </div>

      <div class="card bg-base-200 mb-4">
        <div class="card-body">
          <h2 class="card-title">Wallets ({@count})</h2>
          <form
            phx-change="filter"
            phx-no-unused-field
            id="economy-filter"
            class="flex flex-wrap gap-2 mb-2"
          >
            <input
              type="text"
              name="user_id"
              value={@user_filter}
              placeholder="filter user (id or name)"
              phx-debounce="300"
              class="input input-sm font-mono w-72"
            />
            <input
              type="text"
              name="currency"
              value={@currency_filter}
              placeholder="filter currency"
              phx-debounce="300"
              class="input input-sm font-mono w-40"
            />
          </form>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>User</th><th>Currency</th><th class="text-right">Balance</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={w <- @wallets} id={"wallet-#{w.id}"}>
                  <td class="text-xs" title={w.user_id}>
                    <div class="flex items-center gap-2">
                      <.user_avatar user={w.user} class="size-6 shrink-0" />
                      {user_display(w.user)}
                    </div>
                  </td>
                  <td class="font-mono text-xs">{w.currency}</td>
                  <td class="text-right font-mono">{w.balance}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <div :if={@wallets == []} class="text-center py-6 text-muted">No wallets.</div>
          <div class="mt-4 flex justify-center">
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

      <div class="card bg-base-200 mb-4">
        <div class="card-body">
          <h2 class="card-title">Inventory · grant / consume</h2>
          <form
            phx-change="item_form_change"
            phx-no-unused-field
            id="inventory-form"
            class="flex flex-wrap items-end gap-2 mt-2"
          >
            <input
              type="text"
              name="user_id"
              value={@item_form["user_id"]}
              placeholder="user ID"
              class="input input-sm input-bordered font-mono w-72"
            />
            <input
              type="text"
              name="item"
              value={@item_form["item"]}
              placeholder="item (e.g. health_potion)"
              class="input input-sm input-bordered font-mono w-48"
            />
            <input
              type="number"
              name="quantity"
              value={@item_form["quantity"]}
              min="1"
              placeholder="qty"
              class="input input-sm input-bordered w-24"
            />
            <button type="button" phx-click="grant_item" class="btn btn-primary btn-sm">
              <.icon name="hero-check-badge-solid" class="size-4" /> Grant
            </button>
            <button type="button" phx-click="consume_item" class="btn btn-surface btn-sm">
              <.icon name="hero-minus-circle-solid" class="size-4" /> Consume
            </button>
          </form>
          <div class="overflow-x-auto mt-3">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>User</th><th>Item</th><th class="text-right">Qty</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={i <- @items} id={"item-#{i.id}"}>
                  <td class="text-xs" title={i.user_id}>
                    <div class="flex items-center gap-2">
                      <.user_avatar user={i.user} class="size-6 shrink-0" />
                      {user_display(i.user)}
                    </div>
                  </td>
                  <td class="font-mono text-xs">{i.item}</td>
                  <td class="text-right font-mono">{i.quantity}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <div :if={@items == []} class="text-center py-6 text-muted">No items.</div>
          <.pagination
            page={@items_page}
            total_pages={@items_total_pages}
            total_count={@items_count}
            on_prev="items_prev_page"
            on_next="items_next_page"
            class="mt-4 justify-center"
          />
        </div>
      </div>

      <div class="card bg-base-200">
        <div class="card-body">
          <h2 class="card-title">Ledger ({@ledger_count})</h2>
          <div class="overflow-x-auto">
            <table class="table table-sm">
              <thead>
                <tr>
                  <th>When</th><th>User</th><th>Currency</th><th class="text-right">Δ</th><th class="text-right">
                    After
                  </th><th>Reason</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={e <- @ledger} id={"ledger-#{e.id}"}>
                  <td class="text-xs whitespace-nowrap">
                    <.timestamp at={e.inserted_at} />
                  </td>
                  <td class="text-xs" title={e.user_id}>
                    <div class="flex items-center gap-2">
                      <.user_avatar user={e.user} class="size-6 shrink-0" />
                      {user_display(e.user)}
                    </div>
                  </td>
                  <td class="font-mono text-xs">{e.currency}</td>
                  <td class={[
                    "text-right font-mono",
                    e.delta < 0 && "text-error",
                    e.delta > 0 && "text-success"
                  ]}>
                    {e.delta}
                  </td>
                  <td class="text-right font-mono">{e.balance_after}</td>
                  <td class="text-xs">{e.reason}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <div :if={@ledger == []} class="text-center py-6 text-muted">
            No ledger entries.
          </div>
          <.pagination
            page={@ledger_page}
            total_pages={@ledger_total_pages}
            total_count={@ledger_count}
            on_prev="ledger_prev_page"
            on_next="ledger_next_page"
            class="mt-4 justify-center"
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp failure({:hook_rejected, _} = reason), do: LiveHelpers.failure_message("Failed", reason)
  defp failure(reason) when is_atom(reason), do: "Failed: #{reason}"
  defp failure({_tag, %Ecto.Changeset{} = cs}), do: "Failed: #{Shared.error_summary(cs)}"
end
