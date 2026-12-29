defmodule GamendWeb.UserLive.Settings.PaymentsTab do
  @moduledoc """
  Payments tab of the user settings page: purchase history, entitlements,
  downloads, and Stripe subscription management.
  """

  use GamendWeb, :html
  use GamendWeb.LiveEvents
  import Phoenix.LiveView

  alias Gamend.Payments
  alias Gamend.Payments.Params
  alias GamendWeb.LiveHelpers
  alias GamendWeb.UserLive.Settings.Shared

  require GamendWeb.UserLive.Settings.SettingsTab, as: SettingsTab
  require Gamend.Payments.EntitlementStatus, as: EntitlementStatus
  require Gamend.Payments.ProductKind, as: ProductKind
  require Gamend.Payments.ProviderId, as: ProviderId
  require Gamend.Payments.PurchaseMetadata, as: PurchaseMetadata
  require Gamend.Payments.PurchaseStatus, as: PurchaseStatus
  require Gamend.Payments.GrantKey, as: GrantKey

  @page_size 25

  def assign_defaults(socket) do
    assign(socket,
      payment_purchases: [],
      purchases_page: 1,
      purchases_count: 0,
      purchases_total_pages: 0,
      payment_entitlements: [],
      owned_page: 1,
      owned_count: 0,
      owned_total_pages: 0,
      stripe_customer?: false
    )
  end

  def assign_payment_data(socket) do
    if user = Shared.current_user(socket) do
      socket
      |> assign_purchases(user.id)
      |> assign_owned(user.id)
      |> assign(:stripe_customer?, is_binary(Payments.stripe_customer_id(user)))
    else
      assign_defaults(socket)
    end
  end

  # A checkout the buyer left unpaid (it ran out, or they opened another)
  # took nothing, so it is no payment of theirs: it read "Cancelled", as if
  # something had been taken back. Only `cancelled` with no `purchased_at`:
  # a paid subscription that ended keeps its row. The admin's Payments page
  # still lists it, as "expired, not paid".
  defp assign_purchases(socket, user_id) do
    count = Payments.count_user_purchases(user_id, unpaid: false)
    total_pages = LiveHelpers.total_pages(count, @page_size)
    page = LiveHelpers.clamp_page(socket.assigns.purchases_page, total_pages)

    assign(socket,
      payment_purchases:
        Payments.list_user_purchases(user_id, unpaid: false, page: page, page_size: @page_size),
      purchases_count: count,
      purchases_total_pages: total_pages,
      purchases_page: page
    )
  end

  defp assign_owned(socket, user_id) do
    count = Payments.count_user_entitlements(user_id)
    total_pages = LiveHelpers.total_pages(count, @page_size)
    page = LiveHelpers.clamp_page(socket.assigns.owned_page, total_pages)

    assign(socket,
      payment_entitlements:
        Payments.list_user_entitlements(user_id, page: page, page_size: @page_size),
      owned_count: count,
      owned_total_pages: total_pages,
      owned_page: page
    )
  end

  def tab(assigns) do
    ~H"""
    <div :if={@settings_tab == SettingsTab.payments()} class="mt-6 space-y-6">
      <div class="card bg-base-200 p-4 rounded-lg">
        <div class="flex flex-col gap-3 md:flex-row md:items-center md:justify-between">
          <div>
            <div class="font-semibold text-lg">{gettext("Payments")}</div>
          </div>
          <div class="flex flex-wrap gap-2">
            <%!-- Stripe's hosted portal: cancel, change card, invoices. --%>
            <button
              :if={@stripe_customer?}
              id="open-stripe-portal"
              type="button"
              phx-click="open_stripe_portal"
              class="btn btn-surface btn-sm"
            >
              <.icon name="hero-cog-6-tooth-solid" class="size-4" />
              {gettext("Manage billing")}
            </button>
            <.link
              :if={GamendWeb.MountedRoutes.mounted?(~p"/store")}
              navigate={~p"/store"}
              class="btn btn-sm btn-primary"
            >
              <.icon name="hero-shopping-bag-solid" class="size-4" />
              {gettext("Open Store")}
            </.link>
          </div>
        </div>
      </div>

      <div class="card bg-base-200 p-4 rounded-lg">
        <div>
          <div class="font-semibold text-lg">{gettext("Purchases")}</div>
        </div>

        <%= if @payment_purchases == [] do %>
          <div class="mt-4 rounded-lg border border-base-300 bg-base-100 p-4 text-sm text-muted">
            {gettext("No results.")}
          </div>
        <% else %>
          <div class="overflow-x-auto mt-4">
            <table id="payment-purchases-table" class="table table-zebra w-full min-w-[64rem]">
              <thead>
                <tr>
                  <th>{gettext("Order")}</th>
                  <th>{gettext("Product")}</th>
                  <th>{gettext("Provider")}</th>
                  <th>{gettext("Status")}</th>
                  <th>{gettext("Amount")}</th>
                  <th :if={@user.is_admin}>{gettext("Environment")}</th>
                  <th>{gettext("Date")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={purchase <- @payment_purchases} id={"payment-purchase-#{purchase.id}"}>
                  <td>
                    <div class="font-mono text-xs break-all">{purchase.order_id}</div>
                    <div class="font-mono text-xs text-muted break-all">
                      {purchase.provider_transaction_id || "-"}
                    </div>
                  </td>
                  <td>
                    <div class="font-medium">{payment_product_title(purchase)}</div>
                    <div class="font-mono text-xs text-muted">
                      {payment_product_sku(purchase)}
                    </div>
                  </td>
                  <td>{LiveHelpers.payment_provider_label(purchase.provider)}</td>
                  <td>
                    <div class="flex flex-col items-start gap-2">
                      <span class={["badge badge-sm", payment_status_badge_class(purchase.status)]}>
                        {LiveHelpers.payment_status_label(purchase.status)}
                      </span>
                      <%!-- Until the refund's webhook ends the purchase. --%>
                      <span :if={payment_refund_sent?(purchase)} class="badge badge-sm badge-warning">
                        {gettext("Refund sent")}
                      </span>
                      <button
                        :if={Payments.stripe_refundable?(purchase)}
                        id={"refund-purchase-#{purchase.id}"}
                        type="button"
                        phx-click="refund_stripe_purchase"
                        phx-value-id={purchase.id}
                        data-confirm={
                          gettext(
                            "Refund %{product}? It ends now and the payment goes back to you.",
                            product: payment_product_title(purchase)
                          )
                        }
                        class="btn btn-xs btn-outline btn-warning"
                      >
                        <.icon name="hero-arrow-uturn-left-solid" class="size-4" />
                        {gettext("Refund")}
                      </button>
                    </div>
                  </td>
                  <td>{payment_amount(purchase)}</td>
                  <%!-- Sandbox vs production is setup detail, not the player's. --%>
                  <td :if={@user.is_admin}>{purchase.environment}</td>
                  <td class="whitespace-nowrap"><.timestamp at={purchase.inserted_at} /></td>
                </tr>
              </tbody>
            </table>
          </div>

          <.pagination
            page={@purchases_page}
            total_pages={@purchases_total_pages}
            total_count={@purchases_count}
            on_prev="purchases_prev"
            on_next="purchases_next"
            class="mt-4"
          />
        <% end %>
      </div>

      <div class="card bg-base-200 p-4 rounded-lg">
        <div>
          <div class="font-semibold text-lg">{gettext("Owned")}</div>
        </div>

        <%= if @payment_entitlements == [] do %>
          <div class="mt-4 rounded-lg border border-base-300 bg-base-100 p-4 text-sm text-muted">
            {gettext("No results.")}
          </div>
        <% else %>
          <div class="grid grid-cols-1 md:grid-cols-2 gap-4 mt-4">
            <div
              :for={entitlement <- @payment_entitlements}
              id={"payment-entitlement-#{entitlement.id}"}
              class="rounded-lg border border-base-300 bg-base-100 p-4"
            >
              <div class="flex items-start justify-between gap-3">
                <div>
                  <div class="font-semibold">{payment_entitlement_title(entitlement)}</div>
                  <div class="font-mono text-xs text-muted">{entitlement.key}</div>
                </div>
                <span class={["badge badge-sm", payment_status_badge_class(entitlement.status)]}>
                  {LiveHelpers.payment_status_label(entitlement.status)}
                </span>
              </div>

              <div class="mt-3 grid grid-cols-2 gap-2 text-sm">
                <div>
                  <div class="text-xs uppercase text-muted">{gettext("Kind")}</div>
                  <div>{LiveHelpers.payment_kind_label(payment_entitlement_kind(entitlement))}</div>
                </div>
                <div>
                  <div class="text-xs uppercase text-muted">
                    {payment_entitlement_period_label(entitlement)}
                  </div>
                  <div>
                    <%= if payment_auto_renews?(entitlement) do %>
                      {gettext("Auto-renews")}
                    <% else %>
                      <.timestamp at={entitlement.expires_at} />
                    <% end %>
                  </div>
                </div>
              </div>

              <div class="mt-4 flex flex-wrap justify-end gap-2">
                <button
                  :if={payment_stripe_subscription_cancelable?(entitlement)}
                  type="button"
                  phx-click="cancel_stripe_subscription"
                  phx-value-id={entitlement.id}
                  class="btn btn-sm btn-outline btn-warning"
                >
                  <.icon name="hero-x-mark-solid" class="size-4" />
                  {gettext("Cancel renewal")}
                </button>
                <span
                  :if={payment_subscription_cancel_scheduled?(entitlement)}
                  class="badge badge-warning"
                >
                  {gettext("Cancels at period end")}
                </span>
                <button
                  :if={payment_stripe_subscription_resumable?(entitlement)}
                  id={"resume-subscription-#{entitlement.id}"}
                  type="button"
                  phx-click="resume_stripe_subscription"
                  phx-value-id={entitlement.id}
                  class="btn btn-sm btn-surface"
                >
                  <.icon name="hero-arrow-path-solid" class="size-4" />
                  {gettext("Resume renewal")}
                </button>
                <.link
                  :if={payment_downloadable?(entitlement)}
                  href={~p"/payments/downloads/#{entitlement.id}"}
                  class="btn btn-sm btn-primary"
                >
                  <.icon name="hero-arrow-down-tray-solid" class="size-4" />
                  {gettext("Download")}
                </.link>
              </div>
            </div>
          </div>

          <.pagination
            page={@owned_page}
            total_pages={@owned_total_pages}
            total_count={@owned_count}
            on_prev="owned_prev"
            on_next="owned_next"
            class="mt-4"
          />
        <% end %>
      </div>
    </div>

    <%!-- Data tab --%>
    """
  end

  event("purchases_prev")

  def handle_event("purchases_prev", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:purchases_page) |> assign_payment_data()}

  event("purchases_next")

  def handle_event("purchases_next", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:purchases_page) |> assign_payment_data()}

  event("owned_prev")

  def handle_event("owned_prev", _params, socket),
    do: {:noreply, socket |> LiveHelpers.prev_page(:owned_page) |> assign_payment_data()}

  event("owned_next")

  def handle_event("owned_next", _params, socket),
    do: {:noreply, socket |> LiveHelpers.next_page(:owned_page) |> assign_payment_data()}

  event("open_stripe_portal")

  def handle_event("open_stripe_portal", _params, socket) do
    user = Shared.current_user(socket)
    return_url = GamendWeb.Endpoint.url() <> ~p"/users/settings?tab=payments"

    case user && Payments.create_stripe_billing_portal(user, return_url) do
      {:ok, url} -> {:noreply, redirect(socket, external: url)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, payment_error(reason))}
      nil -> {:noreply, socket}
    end
  end

  event("cancel_stripe_subscription", id: :uuid)

  def handle_event("cancel_stripe_subscription", %{"id" => id}, socket) do
    user = Shared.current_user(socket)

    case Payments.cancel_stripe_subscription_at_period_end(user, parse_payment_id(id)) do
      {:ok, _result} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Subscription will cancel at the end of the period."))
         |> assign_payment_data()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, payment_error(reason))}
    end
  end

  event("resume_stripe_subscription", id: :uuid)

  def handle_event("resume_stripe_subscription", %{"id" => id}, socket) do
    user = Shared.current_user(socket)

    case Payments.resume_stripe_subscription(user, parse_payment_id(id)) do
      {:ok, _result} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Subscription renews again."))
         |> assign_payment_data()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, payment_error(reason)) |> assign_payment_data()}
    end
  end

  event("refund_stripe_purchase", id: :uuid)
  # Refunds and ends the purchase now. Nothing is revoked here: Stripe's
  # refund and cancellation webhooks do it, as for one made in its Dashboard.
  def handle_event("refund_stripe_purchase", %{"id" => id}, socket) do
    user = Shared.current_user(socket)

    case user && Payments.refund_stripe_purchase(user, parse_payment_id(id)) do
      {:ok, _result} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Refund sent. The money is back in 5 to 10 days."))
         |> assign_payment_data()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, payment_error(reason)) |> assign_payment_data()}

      nil ->
        {:noreply, socket}
    end
  end

  defp parse_payment_id(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> uuid
      :error -> nil
    end
  end

  defp parse_payment_id(_id), do: nil

  # Stripe's own message when it sent one; never a raw atom or `inspect/1`.
  defp payment_error(reason) do
    case payment_error_detail(reason) do
      nil -> gettext("Failed")
      detail -> gettext("Failed") <> ": " <> detail
    end
  end

  defp payment_error_detail(%Ecto.Changeset{}), do: gettext("Invalid payment state")

  defp payment_error_detail(:refund_limit_reached),
    do: gettext("This account has used its refunds from here. Contact support for another.")

  defp payment_error_detail(:refund_window_closed),
    do: gettext("The time to ask for a refund has passed.")

  defp payment_error_detail({:stripe_error, %{"message" => message}}) when is_binary(message),
    do: message

  defp payment_error_detail(reason), do: LiveHelpers.error_message(reason)

  defp payment_product_title(%{product: %{title: title}}) when is_binary(title) and title != "",
    do: title

  defp payment_product_title(_purchase), do: "-"

  defp payment_product_sku(%{product: %{sku: sku}}) when is_binary(sku) and sku != "", do: sku
  defp payment_product_sku(_purchase), do: "-"

  defp payment_entitlement_title(%{product: %{title: title}})
       when is_binary(title) and title != "",
       do: title

  # A grant has no product: the title it was granted with
  # (`Payments.grant_entitlement/3`'s `"title"`), else its key.
  defp payment_entitlement_title(%{metadata: %{"title" => title}})
       when is_binary(title) and title != "",
       do: title

  defp payment_entitlement_title(%{key: key}), do: key

  defp payment_entitlement_kind(%{product: %{kind: kind}}) when is_binary(kind), do: kind
  # Given without a purchase: a trial, a reward.
  defp payment_entitlement_kind(%{product: nil, source_purchase_id: nil}),
    do: ProductKind.granted()

  defp payment_entitlement_kind(_entitlement), do: "-"

  defp payment_entitlement_period_label(entitlement) do
    cond do
      payment_subscription_cancel_scheduled?(entitlement) ->
        gettext("Cancels")

      payment_entitlement_kind(entitlement) == ProductKind.subscription() ->
        gettext("Renews")

      true ->
        gettext("Expires")
    end
  end

  defp payment_auto_renews?(entitlement) do
    payment_entitlement_kind(entitlement) == ProductKind.subscription() and
      is_nil(entitlement.expires_at)
  end

  defp payment_amount(%{currency: currency, amount: amount}),
    do: Params.format_amount(amount, currency)

  defp payment_status_badge_class(PurchaseStatus.completed()), do: "badge-success"
  defp payment_status_badge_class(EntitlementStatus.active()), do: "badge-success"
  defp payment_status_badge_class(PurchaseStatus.requires_action()), do: "badge-info"
  defp payment_status_badge_class(PurchaseStatus.pending()), do: "badge-warning"
  defp payment_status_badge_class(PurchaseStatus.refunded()), do: "badge-warning"
  defp payment_status_badge_class(PurchaseStatus.revoked()), do: "badge-error"
  defp payment_status_badge_class(PurchaseStatus.failed()), do: "badge-error"
  defp payment_status_badge_class(_status), do: "badge-ghost"

  defp payment_downloadable?(entitlement), do: is_map(payment_download_config(entitlement))

  defp payment_refund_sent?(%{
         status: PurchaseStatus.completed(),
         metadata: %{"stripe_refund" => %{} = refund}
       }),
       do: is_binary(refund["refund_id"])

  defp payment_refund_sent?(_purchase), do: false

  defp payment_stripe_subscription_cancelable?(entitlement) do
    payment_current_stripe_subscription?(entitlement) and
      not payment_subscription_cancel_scheduled?(entitlement)
  end

  # Until the period ends: after it, Stripe has ended the subscription.
  defp payment_stripe_subscription_resumable?(entitlement) do
    payment_current_stripe_subscription?(entitlement) and
      payment_subscription_cancel_scheduled?(entitlement)
  end

  defp payment_current_stripe_subscription?(entitlement) do
    ((payment_entitlement_kind(entitlement) == ProductKind.subscription() and
        payment_current_entitlement?(entitlement) and
        entitlement.source_purchase) &&
       entitlement.source_purchase.provider == ProviderId.stripe()) and
      payment_stripe_subscription_id(entitlement.source_purchase) != nil
  end

  defp payment_current_entitlement?(%{status: EntitlementStatus.active(), expires_at: nil}),
    do: true

  defp payment_current_entitlement?(%{
         status: EntitlementStatus.active(),
         expires_at: %DateTime{} = expires_at
       }) do
    DateTime.compare(expires_at, DateTime.utc_now(:second)) == :gt
  end

  defp payment_current_entitlement?(_entitlement), do: false

  defp payment_subscription_cancel_scheduled?(entitlement) do
    payment_map_value(entitlement.metadata, "stripe_subscription_cancel_at_period_end") == true or
      payment_map_value(
        entitlement.source_purchase && entitlement.source_purchase.metadata,
        "stripe_subscription_cancel_at_period_end"
      ) ==
        true
  end

  defp payment_stripe_subscription_id(purchase) do
    payment_map_value(purchase.metadata, PurchaseMetadata.stripe_subscription_id()) ||
      payment_map_value(purchase.raw_provider_payload, PurchaseMetadata.stripe_subscription_id()) ||
      payment_nested_stripe_subscription_id(purchase.raw_provider_payload)
  end

  defp payment_nested_stripe_subscription_id(%{"stripe_subscription" => %{"id" => id}})
       when is_binary(id),
       do: id

  defp payment_nested_stripe_subscription_id(%{
         "stripe_session" => %{"subscription" => %{"id" => id}}
       })
       when is_binary(id),
       do: id

  defp payment_nested_stripe_subscription_id(%{"stripe_session" => %{"subscription" => id}})
       when is_binary(id),
       do: id

  defp payment_nested_stripe_subscription_id(_payload), do: nil

  defp payment_download_config(entitlement) do
    entitlement.metadata
    |> payment_map_value(GrantKey.download())
    |> payment_fallback(
      payment_map_value(
        entitlement.product && entitlement.product.grant_config,
        GrantKey.download()
      )
    )
    |> payment_fallback(
      payment_map_value(entitlement.product && entitlement.product.metadata, GrantKey.download())
    )
  end

  defp payment_map_value(nil, _key), do: nil

  defp payment_map_value(map, key) when is_map(map),
    do: map[key] || payment_atom_map_value(map, key)

  defp payment_map_value(_value, _key), do: nil

  defp payment_atom_map_value(map, GrantKey.download()), do: map[:download]

  defp payment_atom_map_value(map, PurchaseMetadata.stripe_subscription_id()),
    do: map[:stripe_subscription_id]

  defp payment_atom_map_value(map, "stripe_subscription_cancel_at_period_end"),
    do: map[:stripe_subscription_cancel_at_period_end]

  defp payment_atom_map_value(_map, _key), do: nil

  defp payment_fallback(nil, value), do: value
  defp payment_fallback(value, _fallback), do: value
end
