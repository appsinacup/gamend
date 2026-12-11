defmodule Gamend.Payments.StoreEvents do
  @moduledoc """
  Apple App Store and Google Play server notifications: verifying them, recording
  them once, and applying what they say to purchases and entitlements.

  Split out of `Gamend.Payments`, which still exposes every function here under
  the same name.
  """

  import Ecto.Query, warn: false
  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Payments
  alias Gamend.Payments.Charges
  alias Gamend.Payments.Params
  alias Gamend.Payments.ProviderConfig
  alias Gamend.Payments.Purchase

  require Gamend.Placeholder, as: Placeholder
  require Gamend.Payments.PaymentEnvironment, as: PaymentEnvironment
  require Gamend.Payments.ProviderId, as: ProviderId
  require Gamend.Payments.PurchaseStatus, as: PurchaseStatus

  @unknown Placeholder.unknown()

  @apple_reversal_notifications ~w(REFUND REVOKE EXPIRED)

  @apple_activation_notifications ~w(
    SUBSCRIBED
    DID_RENEW
    DID_RECOVER
    INTERACTIVE_RENEWAL
    DID_CHANGE_RENEWAL_PREF
    DID_CHANGE_RENEWAL_STATUS
  )

  # Cached catalog/ledger reads keyed by per-entity version counters bumped on
  # every write to that table via tap_bump/2. Products/provider-products change
  # rarely (kept warm through frequent purchases); purchases have their own
  # version so a buy doesn't evict the catalog.

  @spec handle_google_webhook(binary(), binary() | nil) :: {:ok, atom()} | {:error, term()}
  def handle_google_webhook(raw_body, authorization_header) when is_binary(raw_body) do
    with {:ok, event} <-
           Payments.provider_adapter(ProviderId.google()).verify_webhook(
             raw_body,
             authorization_header
           ),
         event <- Params.normalize(event),
         event_id <-
           event["message_id"] || Payments.provider_event_hash(ProviderId.google(), raw_body),
         event_type <- google_event_type(event) do
      Payments.claim_provider_event(ProviderId.google(), event_id, event_type, event, fn ->
        process_google_event(event)
      end)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @spec handle_apple_webhook(binary()) :: {:ok, atom()} | {:error, term()}
  def handle_apple_webhook(raw_body) when is_binary(raw_body) do
    with {:ok, event} <-
           Payments.provider_adapter(ProviderId.apple()).verify_notification(raw_body),
         event <- Params.normalize(event),
         event_id <-
           event["notificationUUID"] || Payments.provider_event_hash(ProviderId.apple(), raw_body),
         event_type when is_binary(event_type) <- event["notificationType"] do
      Payments.claim_provider_event(ProviderId.apple(), event_id, event_type, event, fn ->
        process_apple_event(event)
      end)
    else
      nil -> {:error, :missing_event_type}
      {:error, reason} -> {:error, reason}
    end
  end

  defp process_google_event(%{"testNotification" => _notification}), do: {:ok, :processed}

  defp process_google_event(%{"voidedPurchaseNotification" => notification})
       when is_map(notification) do
    purchase =
      Payments.find_provider_purchase(
        ProviderId.google(),
        notification["orderId"],
        notification["purchaseToken"]
      )

    case purchase do
      %Purchase{} ->
        Payments.revoke_purchase(purchase, %{
          "status" => PurchaseStatus.refunded(),
          "reason" => "google_voided_purchase",
          "payload" => %{"google_notification" => notification}
        })
        |> Payments.processed_result()

      nil ->
        {:ok, :ignored}
    end
  end

  defp process_google_event(%{"oneTimeProductNotification" => notification})
       when is_map(notification) do
    purchase =
      Payments.find_provider_purchase(ProviderId.google(), nil, notification["purchaseToken"])

    case {notification["notificationType"], purchase} do
      {2, %Purchase{} = purchase} ->
        Payments.revoke_purchase(purchase, %{
          "status" => PurchaseStatus.cancelled(),
          "reason" => "google_one_time_product_cancelled",
          "payload" => %{"google_notification" => notification}
        })
        |> Payments.processed_result()

      {_type, %Purchase{} = purchase} ->
        Payments.fulfill_purchase(purchase, %{"google_notification" => notification})
        |> Payments.processed_result()

      _ ->
        {:ok, :ignored}
    end
  end

  defp process_google_event(%{"subscriptionNotification" => notification})
       when is_map(notification) do
    purchase =
      Payments.find_provider_purchase(ProviderId.google(), nil, notification["purchaseToken"])

    case {notification["notificationType"], purchase} do
      {type, %Purchase{} = purchase} when type in [12, 13, 20] ->
        Payments.revoke_purchase(purchase, %{
          "status" => google_subscription_reversal_status(type),
          "reason" => "google_subscription_notification_#{type}",
          # 12 is SUBSCRIPTION_REVOKED, a refund; 13 an expiry, 20 a pending one cancelled.
          "money_returned" => type == 12,
          "payload" => %{"google_notification" => notification}
        })
        |> Payments.processed_result()

      {_type, %Purchase{} = purchase} ->
        refresh_google_subscription(purchase, notification)

      {type, nil} when type not in [12, 13, 20] ->
        adopt_linked_google_subscription(notification)

      _ ->
        {:ok, :ignored}
    end
  end

  defp process_google_event(_event), do: {:ok, :ignored}

  defp acknowledge(validation) do
    adapter = Payments.provider_adapter(ProviderId.google())

    if Code.ensure_loaded?(adapter) and function_exported?(adapter, :acknowledge, 1),
      do: adapter.acknowledge(validation)

    :ok
  end

  # A token no purchase has: a plan change or a resubscribe made in Play's own
  # subscription center, which mints a new token linked to the old one
  # (`linkedPurchaseToken`) and never reaches the app. The old purchase's
  # owner gets the new one, validated as the app would have. A token linked to
  # nothing known is someone else's business, or the app's to validate.
  defp adopt_linked_google_subscription(notification) do
    attrs = %{"purchase_token" => notification["purchaseToken"], "subscription" => true}

    with {:ok, validation} <-
           Payments.provider_adapter(ProviderId.google()).validate_purchase(nil, attrs),
         linked when is_binary(linked) and linked != "" <- validation["linked_purchase_token"],
         %Purchase{user_id: user_id} <-
           Payments.find_provider_purchase(ProviderId.google(), nil, linked),
         %User{} = user <- Accounts.get_user(user_id),
         {:ok, _validated} <- Payments.validate_store_purchase(user, ProviderId.google(), attrs) do
      {:ok, :processed}
    else
      {:error, reason} -> {:error, reason}
      _unlinked -> {:ok, :ignored}
    end
  end

  # A subscription notification (bought, renewed, recovered, auto-renew
  # turned off, …) carries no period, so Play is asked for the subscription
  # as it is now, as Apple's carries its transaction. A renewal moves the
  # purchase's `expires_at`, the entitlement with it, and is revenue.
  defp refresh_google_subscription(%Purchase{} = purchase, notification) do
    payload = %{"google_notification" => notification}

    with {:ok, validation} <-
           Payments.provider_adapter(ProviderId.google()).validate_purchase(nil, %{
             "purchase_token" => notification["purchaseToken"],
             "subscription" => true
           }),
         {:ok, updated} <- Payments.update_purchase_from_validation(purchase, validation) do
      if validation["status"] == PurchaseStatus.completed() do
        with {:ok, fulfilled} <- Payments.fulfill_purchase(updated, payload),
             :ok <- Payments.renew_purchase_entitlement(fulfilled) do
          # A grant whose acknowledgement failed when it was validated is
          # retried here; one already acknowledged is not sent again.
          acknowledge(validation)
          record_google_renewal(purchase, fulfilled, validation)
          {:ok, :processed}
        end
      else
        {:ok, :processed}
      end
    end
  end

  # Play's order id for each renewal is the first one with a suffix
  # (`GPA.…..0`, `GPA.…..1`): a new one on a purchase already sold is a
  # renewal's charge, at the plan's recurring price.
  #
  # Never also a sale: one order id is one purchase row
  # (`purchases_unique_provider_transaction`). A client that validated it
  # first made the newest purchase of the token, which is the one this
  # notification finds, already holding it; one validating it after finds
  # this purchase holding it and is answered as seen. A race between the two
  # loses the update of `provider_transaction_id` to the index, before this.
  defp record_google_renewal(
         %Purchase{status: PurchaseStatus.completed(), provider_transaction_id: before},
         %Purchase{} = updated,
         %{"transaction_id" => order_id} = validation
       )
       when is_binary(order_id) and order_id != before do
    Charges.record_renewal(updated, order_id,
      amount: validation["amount"] || updated.amount,
      currency: validation["currency"] || updated.currency,
      occurred_at: DateTime.utc_now(:second)
    )
  end

  defp record_google_renewal(_purchase, _updated, _validation), do: :ok

  defp process_apple_event(event) do
    transaction = event["decoded_transaction_info"] || %{}
    type = event["notificationType"]

    purchase =
      Payments.find_provider_purchase(
        ProviderId.apple(),
        transaction["transactionId"],
        transaction["originalTransactionId"]
      )

    cond do
      is_nil(purchase) ->
        {:ok, :ignored}

      type in @apple_reversal_notifications or not is_nil(transaction["revocationDate"]) ->
        Payments.revoke_purchase(purchase, %{
          "status" => PurchaseStatus.revoked(),
          "reason" => "apple_#{type}",
          "money_returned" => type == "REFUND",
          "payload" => %{"apple_notification" => event}
        })
        |> Payments.processed_result()

      type in @apple_activation_notifications ->
        with {:ok, updated} <-
               Payments.update_purchase_from_validation(
                 purchase,
                 apple_validation_from_transaction(transaction)
               ),
             {:ok, fulfilled} <-
               Payments.fulfill_purchase(updated, %{"apple_notification" => event}),
             :ok <- Payments.renew_purchase_entitlement(fulfilled) do
          record_apple_renewal(purchase, updated, transaction)
          {:ok, :processed}
        end

      true ->
        {:ok, :ignored}
    end
  end

  # A renewal (or a recovered, or resubscribed, period) is a new transaction
  # on a purchase already sold: the purchase row carries the latest, so revenue
  # keeps its own row, at the price Apple says the buyer paid for it (the
  # catalogue's price when the transaction names none).
  defp record_apple_renewal(
         %Purchase{status: PurchaseStatus.completed(), provider_transaction_id: before},
         %Purchase{} = updated,
         %{"transactionId" => transaction_id} = transaction
       )
       when is_binary(transaction_id) and transaction_id != before do
    currency = Params.normalize_currency(transaction["currency"])

    Charges.record_renewal(updated, transaction_id,
      amount: Params.milliunits_to_minor(transaction["price"], currency) || updated.amount,
      currency: currency || updated.currency,
      occurred_at: Params.parse_datetime(Params.millis_to_iso8601(transaction["purchaseDate"]))
    )
  end

  defp record_apple_renewal(_purchase, _updated, _transaction), do: :ok

  defp google_subscription_reversal_status(20), do: PurchaseStatus.cancelled()
  defp google_subscription_reversal_status(_type), do: PurchaseStatus.revoked()

  defp apple_validation_from_transaction(transaction) do
    %{
      "transaction_id" => transaction["transactionId"],
      "original_transaction_id" => transaction["originalTransactionId"],
      "status" => PurchaseStatus.completed(),
      "quantity" => transaction["quantity"] || 1,
      "environment" => apple_event_environment(transaction["environment"]),
      "expires_at" => Params.millis_to_iso8601(transaction["expiresDate"]),
      "currency" => Params.normalize_currency(transaction["currency"]),
      "amount" => Params.milliunits_to_minor(transaction["price"], transaction["currency"]),
      "raw_payload" => %{"apple_transaction" => transaction}
    }
  end

  defp apple_event_environment("Sandbox"), do: PaymentEnvironment.sandbox()
  defp apple_event_environment("Production"), do: PaymentEnvironment.production()
  defp apple_event_environment("Xcode"), do: PaymentEnvironment.test()
  defp apple_event_environment(_environment), do: ProviderConfig.environment()

  defp google_event_type(%{"voidedPurchaseNotification" => notification})
       when is_map(notification) do
    "voided_purchase:#{notification["refundType"] || @unknown}"
  end

  defp google_event_type(%{"oneTimeProductNotification" => notification})
       when is_map(notification) do
    "one_time_product:#{notification["notificationType"] || @unknown}"
  end

  defp google_event_type(%{"subscriptionNotification" => notification})
       when is_map(notification) do
    "subscription:#{notification["notificationType"] || @unknown}"
  end

  defp google_event_type(%{"testNotification" => _notification}), do: PaymentEnvironment.test()
  defp google_event_type(_event), do: @unknown
end
