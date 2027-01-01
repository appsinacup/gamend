defmodule Gamend.Payments.StripeEvents do
  @moduledoc """
  Stripe: starting a checkout, and keeping purchases and entitlements in step
  with what Stripe says — webhooks as they arrive, reconciliation when one was
  missed, and cancelling a subscription at the end of its period.

  Split out of `Gamend.Payments`, which still exposes every function here under
  the same name.
  """

  import Ecto.Query, warn: false
  require Logger
  alias Gamend.Accounts.User
  alias Gamend.Payments
  alias Gamend.Payments.Charges
  alias Gamend.Payments.Counters
  alias Gamend.Payments.Entitlement
  alias Gamend.Payments.Params
  alias Gamend.Payments.Product
  alias Gamend.Payments.ProviderConfig
  alias Gamend.Payments.Purchase
  alias Gamend.Payments.StripePlanChange
  alias Gamend.Payments.Upgrades
  alias Gamend.Repo

  require Gamend.Payments.CounterName, as: CounterName
  require Gamend.Payments.ProductKind, as: ProductKind
  require Gamend.Payments.ProviderId, as: ProviderId
  require Gamend.Payments.PurchaseMetadata, as: PurchaseMetadata
  require Gamend.Payments.PurchaseStatus, as: PurchaseStatus
  require Gamend.Payments.StripeEvent, as: StripeEvent
  require Gamend.Payments.StripeIdPrefix, as: StripeIdPrefix
  require Gamend.Payments.StripeStatus, as: StripeStatus

  @id "id"

  # What takes money back: a refund, or a dispute. `charge.dispute.closed`
  # is handled apart (a dispute the seller won gives it back).
  @reversal_types ~w(
    charge.refunded refund.created refund.updated charge.refund.updated
    charge.dispute.created charge.dispute.funds_withdrawn
  )

  @doc """
  Open a Stripe Checkout for `attrs` (a client's: product, quantity, return
  URLs). Options are the server's own and never read from `attrs`:

    * `:trial_end` — a `DateTime` a subscription's first charge waits for
      (the card is taken now, the subscription starts `trialing`). Ignored for
      a one-off product, and when it is under 48 hours or over two years
      away, where Stripe would refuse it. For a host that grants a free
      period of its own: buying during it keeps the days already given.

  A subscription bought to replace a shorter one (`Upgrades`, monthly to
  yearly) waits for the period already paid for: its `trial_end` is the
  later of `:trial_end` and that period's end (`Upgrades.trial_end/3`).
  """
  @spec create_stripe_checkout(User.t(), map(), keyword()) ::
          {:ok,
           %{
             purchase: Purchase.t(),
             checkout_url: String.t() | nil,
             provider_session_id: String.t() | nil
           }}
          | {:error, term()}
  def create_stripe_checkout(%User{} = user, attrs, opts \\ []) when is_map(attrs) do
    attrs =
      attrs
      |> Params.normalize()
      |> Payments.client_checkout_attrs()
      # Server-side and last, so a client can never name someone else's
      # customer or grant itself a trial.
      |> Map.put("stripe_customer_id", stripe_customer_id(user))

    Payments.with_checkout_lock(user, fn -> open_checkout(user, attrs, opts) end)
  end

  defp open_checkout(%User{} = user, attrs, opts) do
    with {:ok, provider_product} <- Payments.resolve_provider_product(ProviderId.stripe(), attrs),
         attrs =
           put_trial_end(
             attrs,
             Upgrades.trial_end(user.id, provider_product.product, opts[:trial_end])
           ),
         :ok <- ensure_stripe_checkout_allowed(user, provider_product, attrs),
         {:ok, purchase} <- Payments.create_purchase(user, provider_product, attrs) do
      case Payments.stripe_adapter().create_checkout_session(purchase, provider_product, attrs) do
        {:ok, session} ->
          with {:ok, updated_purchase} <-
                 Payments.mark_purchase_requires_action(purchase, session) do
            Counters.count(
              CounterName.checkout_opened(),
              Payments.purchase_dims(updated_purchase)
            )

            {:ok,
             %{
               purchase: updated_purchase,
               checkout_url: session["url"],
               provider_session_id: session["id"]
             }}
          end

        {:error, reason} ->
          Payments.mark_purchase_failed(purchase, "stripe_checkout_session_failed", reason)
          {:error, reason}
      end
    else
      {:error, reason} ->
        Payments.count_checkout_refused(ProviderId.stripe(), reason)
        {:error, reason}
    end
  end

  defp put_trial_end(attrs, %DateTime{} = trial_end),
    do: Map.put(attrs, "trial_end", DateTime.to_unix(trial_end))

  defp put_trial_end(attrs, _trial_end), do: attrs

  # An entitlement has one open checkout at a time, and an abandoned Stripe one
  # (Back from the payment page, a closed tab) stayed open until Stripe expired
  # it, 24 hours by default: the buyer who left the yearly plan for lifetime got
  # `:purchase_already_in_progress`. A new request is the buyer's intent now, so
  # each open Stripe session for that entitlement is expired at Stripe and its
  # purchase cancelled, and the checks run again. Stripe expires only an open
  # session, so one paid (or being paid) meanwhile stays and still refuses, or
  # answers `:already_owned` once fulfilled. Another provider's open purchase
  # is left as it is, and refuses as before.
  defp ensure_stripe_checkout_allowed(%User{} = user, provider_product, attrs) do
    case Payments.ensure_checkout_allowed(user, provider_product, attrs) do
      {:error, :purchase_already_in_progress} ->
        key =
          Payments.entitlement_key(
            provider_product.product,
            Payments.subject(attrs["metadata"])
          )

        release_stripe_checkouts(user.id, key)
        Payments.ensure_checkout_allowed(user, provider_product, attrs)

      result ->
        result
    end
  end

  @doc false
  # Every open Stripe checkout of `user_id` for the entitlement `key`, closed.
  def release_stripe_checkouts(user_id, key) do
    user_id
    |> Payments.purchases_in_progress(key)
    |> Enum.each(&release_stripe_checkout/1)
  end

  defp release_stripe_checkout(
         %Purchase{
           provider: ProviderId.stripe(),
           provider_transaction_id: StripeIdPrefix.checkout_session() <> _rest = session_id
         } =
           purchase
       ) do
    with {:ok, session} <- Payments.stripe_adapter().expire_checkout_session(session_id),
         %{"status" => StripeStatus.expired()} = session <- Params.normalize(session) do
      mark_stripe_checkout_expired(purchase, session)
    else
      _not_open ->
        # Read it back and let the purchase follow Stripe: cancelled if it had
        # expired, fulfilled if it was paid, left open while a payment clears.
        with {:error, reason} <- reconcile_stripe_purchase(purchase) do
          Logger.warning(
            "Stripe checkout could not be released",
            purchase_id: purchase.id,
            order_id: purchase.order_id,
            reason: inspect(reason)
          )
        end
    end
  end

  defp release_stripe_checkout(%Purchase{}), do: :ok

  defp mark_stripe_checkout_expired(%Purchase{} = purchase, session) do
    purchase
    |> Purchase.changeset(%{
      status: PurchaseStatus.cancelled(),
      metadata: with_checkout_decline(purchase, session),
      raw_provider_payload:
        Params.merge_payload(purchase.raw_provider_payload, %{"stripe_session" => session})
    })
    |> Repo.update()
    |> Payments.tap_bump({:payments, :purchase_version})
  end

  # A checkout that ended unpaid reads as never tried, unless a card was
  # refused in it: that refusal (`Providers.Stripe.checkout_decline/1`) on
  # the purchase, under `checkout_decline`, for the admin's Payments page.
  defp with_checkout_decline(%Purchase{metadata: metadata}, session) do
    case Payments.stripe_adapter().checkout_decline(session) do
      %{} = decline -> Map.put(metadata || %{}, PurchaseMetadata.checkout_decline(), decline)
      nil -> metadata
    end
  end

  @doc """
  The Stripe customer this account has paid as, or nil: the newest Stripe
  purchase whose stored checkout session names one. Stripe creates the customer
  at checkout (subscriptions always; one-off payments since
  `customer_creation: "always"`), and `checkout.session.completed` stores the
  session on the purchase.
  """
  @spec stripe_customer_id(User.t()) :: String.t() | nil
  def stripe_customer_id(%User{id: user_id}) do
    from(p in Purchase,
      where: p.user_id == ^user_id and p.provider == ^ProviderId.stripe(),
      order_by: [desc: p.inserted_at],
      select: p.raw_provider_payload
    )
    |> Repo.all()
    |> Enum.find_value(&payload_customer_id/1)
  end

  defp payload_customer_id(%{} = payload) do
    [payload["stripe_session"], payload["stripe_subscription"]]
    |> Enum.find_value(fn
      %{"customer" => StripeIdPrefix.customer() <> _ = id} -> id
      %{"customer" => %{"id" => StripeIdPrefix.customer() <> _ = id}} -> id
      _ -> nil
    end)
  end

  defp payload_customer_id(_payload), do: nil

  @doc """
  Open Stripe's customer portal for this account: cancel, change card, download
  invoices. `{:error, :no_stripe_customer}` when the account never paid through
  Stripe Checkout.
  """
  @spec create_stripe_billing_portal(User.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  def create_stripe_billing_portal(%User{} = user, return_url) when is_binary(return_url) do
    with customer_id when is_binary(customer_id) <- stripe_customer_id(user),
         {:ok, %{"url" => url}} when is_binary(url) <-
           Payments.stripe_adapter().create_billing_portal_session(customer_id, return_url) do
      Counters.count("portal.opened")
      {:ok, url}
    else
      nil ->
        {:error, :no_stripe_customer}

      {:ok, _session} ->
        Logger.warning("Stripe portal session came back without a url user_id=#{user.id}")
        {:error, :stripe_portal_without_url}

      {:error, reason} ->
        # Usually the portal is not activated in the Stripe Dashboard.
        Logger.warning(
          "Stripe portal session failed user_id=#{user.id} reason=#{inspect(reason) |> String.slice(0, 500)}"
        )

        {:error, reason}
    end
  end

  @doc """
  Verify, record and handle one Stripe webhook delivery.

  Every answer is logged and counted (`payments.webhook`): a refused
  signature at warning (a wrong signing secret refuses every delivery, and
  only the logs say so), a handler that failed at error with the event's id
  and type (Stripe retries it, and it stays unprocessed in `provider_events`
  until one succeeds), and a processed or ignored one at info.
  """
  @spec handle_stripe_webhook(binary(), binary() | nil) :: {:ok, atom()} | {:error, term()}
  def handle_stripe_webhook(raw_body, signature) when is_binary(raw_body) do
    with {:ok, event} <- Payments.stripe_adapter().verify_webhook(raw_body, signature),
         event <- Params.normalize(event),
         {:ok, event_id} <- Params.required_value(event, @id),
         event_type when is_binary(event_type) <- event["type"] do
      check_event_version(event, event_id)

      ProviderId.stripe()
      |> Payments.claim_provider_event(event_id, event_type, event, fn ->
        process_stripe_event(event)
      end)
      |> report_webhook(event_id, event_type)
    else
      nil -> refused_webhook(:missing_event_type)
      {:error, reason} -> refused_webhook(reason)
    end
  end

  # An event's object comes in the webhook endpoint's API version, set in the
  # Stripe Dashboard, not in the version this server asks with. Inside one
  # release Stripe only adds fields, so another date of the same release is
  # fine; another release reads other shapes (a period moved, a field gone).
  # Still handled, since refusing it would lose a payment, but said loudly.
  defp check_event_version(event, event_id) do
    expected = ProviderConfig.stripe_api_version()
    sent = event["api_version"]

    if is_binary(sent) and
         ProviderConfig.stripe_api_release(sent) != ProviderConfig.stripe_api_release(expected) do
      Logger.warning(
        "Stripe webhook in API version #{sent}, expected the #{ProviderConfig.stripe_api_release(expected)} release " <>
          "(#{expected}) event_id=#{event_id}: set the webhook endpoint's version in the Stripe Dashboard"
      )

      Counters.count(CounterName.webhook(),
        provider: ProviderId.stripe(),
        result: "version_mismatch"
      )
    end
  end

  defp report_webhook({:ok, result} = answer, event_id, event_type) do
    Logger.info("Stripe webhook #{result} type=#{event_type} event_id=#{event_id}")

    Counters.count(CounterName.webhook(),
      provider: ProviderId.stripe(),
      type: event_type,
      result: result
    )

    answer
  end

  defp report_webhook({:error, reason} = answer, event_id, event_type) do
    Logger.error(
      "Stripe webhook failed type=#{event_type} event_id=#{event_id} " <>
        "reason=#{inspect(reason) |> String.slice(0, 1_000)}"
    )

    Counters.count(CounterName.webhook(),
      provider: ProviderId.stripe(),
      type: event_type,
      result: PurchaseStatus.failed()
    )

    answer
  end

  defp refused_webhook(reason) do
    Logger.warning(
      "Stripe webhook refused reason=#{inspect(reason) |> String.slice(0, 500)} " <>
        "(check the endpoint's signing secret)"
    )

    Counters.count(CounterName.webhook(),
      provider: ProviderId.stripe(),
      result: "refused",
      reason: Payments.provider_error_code(reason)
    )

    {:error, reason}
  end

  @spec reconcile_stripe_purchase(Purchase.t()) ::
          {:ok, %{purchase: Purchase.t(), result: atom(), stripe_session: map()}}
          | {:error, term()}
  def reconcile_stripe_purchase(
        %Purchase{
          provider: ProviderId.stripe(),
          provider_transaction_id: StripeIdPrefix.checkout_session() <> _rest = session_id
        } = purchase
      ) do
    with {:ok, session} <- Payments.stripe_adapter().retrieve_checkout_session(session_id),
         session <- Params.normalize(session),
         :ok <- ensure_stripe_session_matches_purchase(purchase, session),
         {:ok, updated_purchase, result} <-
           reconcile_stripe_purchase_from_session(purchase, session) do
      {:ok, %{purchase: updated_purchase, result: result, stripe_session: session}}
    end
  end

  def reconcile_stripe_purchase(%Purchase{provider: ProviderId.stripe()}),
    do: {:error, :missing_stripe_session_id}

  def reconcile_stripe_purchase(%Purchase{}), do: {:error, :not_stripe_purchase}

  @spec cancel_stripe_subscription_at_period_end(User.t(), Ecto.UUID.t()) ::
          {:ok,
           %{purchase: Purchase.t(), entitlement: Entitlement.t(), stripe_subscription: map()}}
          | {:error, term()}
  def cancel_stripe_subscription_at_period_end(%User{} = user, entitlement_id),
    do: put_stripe_cancel_at_period_end(user, entitlement_id, :cancel)

  @doc """
  Takes back a cancellation scheduled for the period end, so the
  subscription renews again. Stripe refuses it once the subscription ended.
  """
  @spec resume_stripe_subscription(User.t(), Ecto.UUID.t()) ::
          {:ok,
           %{purchase: Purchase.t(), entitlement: Entitlement.t(), stripe_subscription: map()}}
          | {:error, term()}
  def resume_stripe_subscription(%User{} = user, entitlement_id),
    do: put_stripe_cancel_at_period_end(user, entitlement_id, :resume)

  defp put_stripe_cancel_at_period_end(user, entitlement_id, action)
       when is_binary(entitlement_id) do
    with {:ok, %Entitlement{} = entitlement} <-
           Payments.get_user_subscription_entitlement(user, entitlement_id),
         %Purchase{} = purchase <- entitlement.source_purchase,
         {:ok, subscription_id} <- stripe_subscription_id(purchase),
         {:ok, subscription} <- stripe_put_cancel_at_period_end(subscription_id, action),
         subscription <- Params.normalize(subscription),
         {:ok, updated_purchase} <-
           update_purchase_from_stripe_subscription(
             purchase,
             subscription,
             stripe_cancel_result(action)
           ),
         {:ok, updated_entitlements} <-
           update_entitlements_from_stripe_subscription(updated_purchase, subscription) do
      updated_entitlement =
        Enum.find(updated_entitlements, &(&1.id == entitlement.id)) ||
          Entitlement
          |> Repo.get(entitlement_id)
          |> Repo.preload([:product, :source_purchase])

      {:ok,
       %{
         purchase: updated_purchase,
         entitlement: updated_entitlement,
         stripe_subscription: subscription
       }}
    else
      %Purchase{} -> {:error, :not_stripe_subscription}
      {:error, reason} -> {:error, reason}
    end
  end

  defp put_stripe_cancel_at_period_end(%User{}, _entitlement_id, _action),
    do: {:error, :invalid_entitlement_id}

  defp stripe_put_cancel_at_period_end(subscription_id, :cancel),
    do: Payments.stripe_adapter().cancel_subscription_at_period_end(subscription_id)

  defp stripe_put_cancel_at_period_end(subscription_id, :resume),
    do: Payments.stripe_adapter().resume_subscription(subscription_id)

  defp stripe_cancel_result(:cancel), do: "cancel_at_period_end"
  defp stripe_cancel_result(:resume), do: "resume"

  # A checkout session this server did not open (a Payment Link, a product
  # sold another way, an app on the same Stripe account that is not a Gamend)
  # carries none of the metadata `Providers.Stripe` puts on ours. It used to
  # answer 404, which Stripe retries for three days and, past that, can
  # disable the endpoint over, taking every real delivery with it. Another
  # Gamend's carries the same metadata: `checkout_purchase/1`.
  defp process_stripe_event(%{
         "type" => "checkout.session." <> step,
         "data" => %{"object" => object}
       })
       when is_map(object) do
    if ours?(object), do: process_checkout_session(step, object), else: {:ok, :ignored}
  end

  defp process_stripe_event(%{"type" => "charge.succeeded", "data" => %{"object" => object}})
       when is_map(object) do
    case Payments.purchase_from_provider_object(object) do
      {:ok, purchase} ->
        with {:ok, _updated} <- update_purchase_from_stripe_charge(purchase, object),
             do: {:ok, :processed}

      # A subscription's charges carry none of the checkout's metadata, so
      # they were all ignored here. Traced to the subscription through their
      # invoice, as a refund of one is, each later one is a renewal's revenue,
      # and the proof that the period its invoice bills is paid for
      # (`settle_invoice/3`). The purchase is not linked to the charge: its
      # original transaction is the subscription, which every later event
      # finds it by.
      {:error, :purchase_not_found} ->
        case invoice_subscription_purchase(object) do
          {:ok, purchase, invoice} ->
            record_renewal_charge(purchase, object)
            with :ok <- settle_invoice(purchase, object, invoice), do: {:ok, :processed}

          {:error, :purchase_not_found} ->
            {:ok, :ignored}
        end
    end
  end

  defp process_stripe_event(%{"type" => type, "data" => %{"object" => object}})
       when type in @reversal_types and is_map(object) do
    # Only a reversal that took the money revokes: a refund that succeeded in
    # full, or a dispute. `Payments.reversal_effective?/2` says which.
    if Payments.reversal_effective?(type, object) do
      case reversal_purchase(object) do
        {:ok, purchase} ->
          reverse_purchase(type, purchase, object)

        {:error, :purchase_not_found} ->
          unlinked_reversal(type, object)

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:ok, :ignored}
    end
  end

  # A dispute the seller won hands a one-off purchase back. A subscription's
  # was cancelled when the dispute opened (`end_subscription/1`), so there is
  # nothing to resume; the buyer can subscribe again.
  defp process_stripe_event(%{"type" => "charge.dispute.closed", "data" => %{"object" => object}})
       when is_map(object) do
    with true <- object["status"] in ["won", "warning_closed"],
         {:ok, purchase} <- reversal_purchase(object),
         {:ok, %Purchase{}} <- Payments.restore_purchase(purchase, %{"stripe_dispute" => object}) do
      {:ok, :processed}
    else
      false -> {:ok, :ignored}
      {:ok, :unchanged} -> {:ok, :ignored}
      {:error, :purchase_not_found} -> {:ok, :ignored}
      {:error, reason} -> {:error, reason}
    end
  end

  defp process_stripe_event(%{
         "type" => "customer.subscription.updated",
         "data" => %{"object" => object}
       })
       when is_map(object) do
    with {:ok, purchase} <- Payments.purchase_from_provider_object(object),
         {:ok, _purchase, _entitlements} <-
           sync_stripe_subscription(purchase, object, "subscription_updated") do
      {:ok, :processed}
    else
      {:error, :purchase_not_found} -> {:ok, :ignored}
      {:error, reason} -> {:error, reason}
    end
  end

  defp process_stripe_event(%{
         "type" => "customer.subscription.deleted",
         "data" => %{"object" => object}
       })
       when is_map(object) do
    with {:ok, purchase} <- Payments.purchase_from_provider_object(object),
         {:ok, updated} <-
           update_purchase_from_stripe_subscription(purchase, object, "subscription_deleted"),
         {:ok, _purchase} <-
           Payments.revoke_purchase(updated, %{
             "status" => PurchaseStatus.cancelled(),
             "reason" => "customer.subscription.deleted",
             "payload" => %{"stripe_subscription" => object}
           }) do
      {:ok, :processed}
    else
      {:error, :purchase_not_found} -> {:ok, :ignored}
      {:error, reason} -> {:error, reason}
    end
  end

  defp process_stripe_event(_event), do: {:ok, :ignored}

  defp process_checkout_session(StripeStatus.completed(), object) do
    with {:ok, %Purchase{} = purchase} <- checkout_purchase(object),
         {:ok, updated} <- update_purchase_from_stripe_session(purchase, object) do
      if stripe_session_paid?(object) do
        with {:ok, _purchase} <- Payments.fulfill_purchase(updated, %{"stripe_session" => object}) do
          {:ok, :processed}
        end
      else
        {:ok, :processed}
      end
    end
  end

  defp process_checkout_session("async_payment_succeeded", object) do
    with {:ok, %Purchase{} = purchase} <- checkout_purchase(object),
         {:ok, updated} <- update_purchase_from_stripe_session(purchase, object),
         {:ok, _purchase} <- Payments.fulfill_purchase(updated, %{"stripe_session" => object}) do
      {:ok, :processed}
    end
  end

  defp process_checkout_session("async_payment_failed", object) do
    with {:ok, %Purchase{} = purchase} <- checkout_purchase(object),
         {:ok, _purchase, :failed} <-
           update_purchase_from_stripe_reconciliation(
             purchase,
             object,
             PurchaseStatus.failed(),
             :failed
           ) do
      {:ok, :processed}
    end
  end

  # An expired session took no money, so with no purchase there is nothing to
  # cancel: another server on this Stripe account opened it, with the same
  # metadata (`ours?/1` cannot tell). A paid session with no purchase stays an
  # error above. Answering 404 here had Stripe retry for three days.
  defp process_checkout_session(StripeStatus.expired(), object) do
    case Payments.purchase_from_provider_object(object) do
      {:ok, purchase} ->
        _ = mark_stripe_checkout_expired(purchase, object)
        {:ok, :processed}

      {:error, :purchase_not_found} ->
        Logger.info(
          "Stripe checkout expired with no purchase here session=#{object["id"]} " <>
            "metadata=#{inspect(object["metadata"])}"
        )

        {:ok, :ignored}
    end
  end

  defp process_checkout_session(_step, _object), do: {:ok, :ignored}

  # The purchase a checkout pays for. Stripe sends every endpoint on the
  # account every event, so a Gamend sharing this Stripe account with another
  # gets that one's checkouts too, with the same metadata. One whose
  # `gamend_origin` is another server's (`ProviderConfig.stripe_checkout_origin/0`)
  # answers `{:ok, :ignored}`, which the callers' `with` passes through: it
  # was a 404, retried for three days. A paid checkout of ours with no
  # purchase stays an error, and so does one with no origin (opened before
  # servers stamped one, or by a Gamend that does not). The purchase is
  # looked up first, so a checkout opened before the webhook secret changed
  # still finds its own.
  defp checkout_purchase(object) do
    case Payments.purchase_from_provider_object(object) do
      {:error, :purchase_not_found} = missing ->
        if opened_elsewhere?(object) do
          Logger.info(
            "Stripe checkout opened by another server on this account session=#{object["id"]} " <>
              "origin=#{object["metadata"]["gamend_origin"]}"
          )

          {:ok, :ignored}
        else
          missing
        end

      found ->
        found
    end
  end

  defp opened_elsewhere?(%{"metadata" => %{"gamend_origin" => origin}}) when is_binary(origin),
    do: origin != ProviderConfig.stripe_checkout_origin()

  defp opened_elsewhere?(_object), do: false

  defp ours?(%{"metadata" => %{} = metadata}),
    do: is_binary(metadata["purchase_id"]) or is_binary(metadata["order_id"])

  defp ours?(_object), do: false

  # The purchase a refund or dispute is about. A one-off payment's charge
  # carries the purchase id (`payment_intent_data.metadata`), or was linked by
  # `charge.succeeded`. A subscription's invoice charge carries neither:
  # Stripe copies `subscription_data.metadata` onto the subscription only. So
  # those were never found, and a dispute on a subscription payment revoked
  # nothing. The payment is traced to its invoice (`InvoicePayment`), whose
  # subscription is the purchase's `provider_original_transaction_id`.
  defp reversal_purchase(object) do
    case Payments.purchase_from_provider_object(object) do
      {:error, :purchase_not_found} -> purchase_from_invoice_subscription(object)
      other -> other
    end
  end

  defp purchase_from_invoice_subscription(object) do
    with {:ok, purchase, _invoice} <- invoice_subscription_purchase(object), do: {:ok, purchase}
  end

  # The same, with the invoice the payment paid.
  defp invoice_subscription_purchase(object) do
    adapter = Payments.stripe_adapter()

    with StripeIdPrefix.payment_intent() <> _ = payment_intent <-
           object_ref(object["payment_intent"]),
         true <-
           Code.ensure_loaded?(adapter) and function_exported?(adapter, :list_invoice_payments, 1),
         {:ok, %{"data" => [_ | _] = payments}} <- adapter.list_invoice_payments(payment_intent),
         {"sub_" <> _ = subscription_id, invoice} <-
           Enum.find_value(payments, &payment_subscription/1),
         %Purchase{user_id: user_id} = purchase when is_binary(user_id) <-
           Payments.get_purchase_by_provider_original_transaction(
             ProviderId.stripe(),
             subscription_id
           ) do
      {:ok, purchase, invoice}
    else
      {:error, reason} -> {:error, reason}
      _not_found -> {:error, :purchase_not_found}
    end
  end

  defp payment_subscription(%{"invoice" => %{} = invoice}) do
    case object_ref(get_in(invoice, ["parent", "subscription_details", "subscription"])) do
      nil -> nil
      subscription_id -> {subscription_id, invoice}
    end
  end

  defp payment_subscription(_payment), do: nil

  defp object_ref(%{"id" => id}) when is_binary(id), do: id
  defp object_ref(id) when is_binary(id), do: id
  defp object_ref(_value), do: nil

  defp reversal_charge_id(%{"object" => "charge", "id" => id}) when is_binary(id), do: id
  defp reversal_charge_id(%{"charge" => charge}), do: object_ref(charge)
  defp reversal_charge_id(_object), do: nil

  defp reverse_purchase(type, %Purchase{} = purchase, object) do
    with {:ok, revoked} <-
           Payments.revoke_purchase(purchase, %{
             "status" => stripe_reversal_status(type),
             "reason" => type,
             "payload" => %{"stripe_event_object" => object},
             "money_returned" => true,
             "refund_amount" => reversal_amount(object),
             "refund_currency" => object["currency"]
           }) do
      end_subscription(revoked)
      {:ok, :processed}
    end
  end

  # What the reversal took: a charge says how much of it was refunded, a
  # refund and a dispute say their own amount.
  defp reversal_amount(%{"object" => "charge", "amount_refunded" => amount})
       when is_integer(amount),
       do: amount

  defp reversal_amount(%{"amount" => amount}) when is_integer(amount), do: amount
  defp reversal_amount(_object), do: nil

  # A subscription's later charges (each renewal, the first charge at the end
  # of a trial) land on the purchase that started it, which keeps only the
  # checkout's amount; each is a revenue row of its own. The checkout's own
  # charge is the purchase's sale (`Charges.record_sale/1`), told apart by
  # time: it is made as the purchase completes, and Stripe's shortest period
  # or trial is a day. A charge seen before the purchase completed is that one.
  @renewal_after_seconds 12 * 3600

  defp record_renewal_charge(
         %Purchase{
           product: %Product{kind: ProductKind.subscription()},
           purchased_at: %DateTime{} = paid_at
         } =
           purchase,
         %{"id" => "ch_" <> _ = charge_id, "status" => StripeStatus.succeeded()} = charge
       ) do
    charged_at = Params.unix_seconds_to_datetime(charge["created"]) || DateTime.utc_now(:second)

    if DateTime.diff(charged_at, paid_at) > @renewal_after_seconds do
      Charges.record_renewal(purchase, charge_id,
        amount: charge["amount"],
        currency: Params.normalize_currency(charge["currency"]),
        occurred_at: charged_at
      )
    end

    :ok
  end

  defp record_renewal_charge(_purchase, _charge), do: :ok

  # A subscription's charge that went through settles what its invoice
  # bills: its rows are paid through the latest period on the invoice's
  # lines, the proof an `active` status is not (`active_paid_through/4`).
  # Only ever later, and only that: the rows' end is the subscription's to
  # move (`update_entitlements_from_stripe_subscription/2`). An invoice with
  # no lines in it settles nothing here, and the next period's start does.
  defp settle_invoice(
         %Purchase{id: purchase_id},
         %{"status" => StripeStatus.succeeded()},
         invoice
       ) do
    case invoice_period_end(invoice) do
      %DateTime{} = paid_through ->
        from(e in Entitlement, where: e.source_purchase_id == ^purchase_id)
        |> Repo.all()
        |> Enum.reduce_while(:ok, fn entitlement, :ok ->
          Payments.change_entitlement(entitlement, fn
            %Entitlement{source_purchase_id: ^purchase_id} = row -> paid_attrs(row, paid_through)
            _taken_over -> :unchanged
          end)
          |> case do
            {:ok, _rows} -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, reason}}
          end
        end)

      nil ->
        :ok
    end
  end

  defp settle_invoice(_purchase, _charge, _invoice), do: :ok

  defp paid_attrs(%Entitlement{} = row, %DateTime{} = paid_through) do
    metadata = row.metadata || %{}
    known = Params.parse_datetime(metadata[PurchaseMetadata.paid_through()]) || row.expires_at

    if is_nil(known) or DateTime.after?(paid_through, known) do
      %{
        metadata:
          Map.put(metadata, PurchaseMetadata.paid_through(), Params.datetime_iso(paid_through))
      }
    else
      :unchanged
    end
  end

  defp invoice_period_end(%{"lines" => %{"data" => lines}}) when is_list(lines) do
    lines
    |> Enum.map(fn
      %{"period" => %{"end" => seconds}} -> Params.unix_seconds_to_datetime(seconds)
      _line -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&DateTime.to_unix/1, fn -> nil end)
  end

  defp invoice_period_end(_invoice), do: nil

  # Money taken back from a subscription ends the subscription too. Revoking
  # the entitlement alone left Stripe renewing it: charged every period, with
  # nothing to show for it. A refund through `StripeRefunds` cancelled it
  # already, and the shared idempotency key makes this call answer that same
  # cancellation instead of trying a second. A failure is logged and left: the
  # entitlement is gone either way, and the subscription can be cancelled in
  # the Dashboard.
  defp end_subscription(%Purchase{product: %Product{kind: ProductKind.subscription()}} = purchase) do
    adapter = Payments.stripe_adapter()

    with {:ok, subscription_id} <- stripe_subscription_id(purchase),
         false <-
           (purchase.metadata || %{})["stripe_subscription_status"] in [
             StripeStatus.canceled(),
             StripeStatus.incomplete_expired()
           ],
         true <- function_exported?(adapter, :cancel_subscription_now, 2) do
      case adapter.cancel_subscription_now(subscription_id,
             idempotency_key: "refund-cancel-#{purchase.id}"
           ) do
        {:ok, _subscription} ->
          Logger.info(
            "Stripe subscription cancelled after a reversal subscription_id=#{subscription_id} purchase_id=#{purchase.id}"
          )

        {:error, reason} ->
          Logger.warning(
            "Stripe subscription not cancelled after a reversal subscription_id=#{subscription_id} " <>
              "purchase_id=#{purchase.id} reason=#{inspect(reason) |> String.slice(0, 500)}"
          )
      end
    end

    :ok
  end

  defp end_subscription(_purchase), do: :ok

  # Money moved on a charge no purchase here owns. Normal for a Stripe account
  # shared with something else; for this server's own sale it means a
  # purchase lost its link, and the goods were not taken back. A charge or a
  # refund stamped with another server's `gamend_origin` is that server's to
  # answer, so it is said at info; one stamped by no one (a Dashboard refund,
  # a sale from before servers stamped one) still warns.
  defp unlinked_reversal(type, object) do
    message =
      "Stripe #{type} matches no purchase id=#{object["id"]} charge=#{inspect(reversal_charge_id(object))}"

    if opened_elsewhere?(object) do
      Logger.info(message <> " origin=#{object["metadata"]["gamend_origin"]}")
    else
      Logger.warning(message)
    end

    {:ok, :ignored}
  end

  defp ensure_stripe_session_matches_purchase(%Purchase{} = purchase, session) do
    metadata = session["metadata"] || %{}

    cond do
      stripe_metadata_purchase_mismatch?(metadata["purchase_id"], purchase.id) ->
        {:error, :stripe_session_purchase_mismatch}

      is_binary(metadata["order_id"]) and metadata["order_id"] != purchase.order_id ->
        {:error, :stripe_session_order_mismatch}

      true ->
        :ok
    end
  end

  defp stripe_metadata_purchase_mismatch?(nil, _purchase_id), do: false
  defp stripe_metadata_purchase_mismatch?("", _purchase_id), do: false
  defp stripe_metadata_purchase_mismatch?(purchase_id, purchase_id), do: false

  defp stripe_metadata_purchase_mismatch?(purchase_id, _expected_id)
       when is_binary(purchase_id),
       do: true

  defp stripe_metadata_purchase_mismatch?(_purchase_id, _expected_id), do: true

  defp reconcile_stripe_purchase_from_session(
         %Purchase{status: PurchaseStatus.completed()} = purchase,
         session
       ) do
    if stripe_session_paid?(session) do
      with {:ok, updated} <- update_purchase_from_stripe_session(purchase, session),
           {:ok, _entitlements} <- maybe_update_entitlements_from_stripe_purchase(updated) do
        {:ok, Payments.preload_purchase(updated), :already_completed}
      end
    else
      {:ok, Payments.preload_purchase(purchase), :already_completed}
    end
  end

  # "cancelled" is final too. A session cannot be paid once it expired, and a
  # subscription that ended (or was cancelled by a refund) still reads paid
  # here: fulfilling it again would hand back what its end took away, until a
  # period end Stripe has already left behind.
  defp reconcile_stripe_purchase_from_session(%Purchase{status: status} = purchase, _session)
       when status in [
              PurchaseStatus.refunded(),
              PurchaseStatus.revoked(),
              PurchaseStatus.cancelled()
            ] do
    {:ok, Payments.preload_purchase(purchase), :unchanged}
  end

  defp reconcile_stripe_purchase_from_session(%Purchase{} = purchase, session) do
    cond do
      stripe_session_paid?(session) ->
        with {:ok, updated} <- update_purchase_from_stripe_session(purchase, session),
             {:ok, fulfilled} <-
               Payments.fulfill_purchase(
                 updated,
                 stripe_reconciliation_payload(session, "fulfilled")
               ) do
          {:ok, fulfilled, :fulfilled}
        end

      session["status"] == StripeStatus.expired() ->
        update_purchase_from_stripe_reconciliation(
          purchase,
          session,
          PurchaseStatus.cancelled(),
          :cancelled
        )

      stripe_payment_failed?(session) ->
        update_purchase_from_stripe_reconciliation(
          purchase,
          session,
          PurchaseStatus.failed(),
          :failed
        )

      session["status"] == StripeStatus.open() ->
        update_purchase_from_stripe_reconciliation(
          purchase,
          session,
          PurchaseStatus.requires_action(),
          :still_open
        )

      true ->
        update_purchase_from_stripe_reconciliation(
          purchase,
          session,
          PurchaseStatus.requires_action(),
          :payment_processing
        )
    end
  end

  defp stripe_session_paid?(%{"payment_status" => status})
       when status in [StripeStatus.paid(), "no_payment_required"],
       do: true

  defp stripe_session_paid?(_session), do: false

  defp stripe_payment_failed?(session) do
    session["status"] == "complete" and
      stripe_payment_intent_status(session) in ["canceled", "requires_payment_method"]
  end

  defp stripe_payment_intent_status(%{"payment_intent" => %{"status" => status}}), do: status
  defp stripe_payment_intent_status(_session), do: nil

  defp update_purchase_from_stripe_reconciliation(%Purchase{} = purchase, session, status, result) do
    metadata =
      if status == PurchaseStatus.cancelled(),
        do: with_checkout_decline(purchase, session),
        else: purchase.metadata

    purchase
    |> Purchase.changeset(%{
      status: status,
      metadata: metadata,
      raw_provider_payload:
        Params.merge_payload(
          purchase.raw_provider_payload,
          stripe_reconciliation_payload(session, result)
        )
    })
    |> Repo.update()
    |> Payments.tap_bump({:payments, :purchase_version})
    |> case do
      {:ok, updated} -> {:ok, Payments.preload_purchase(updated), result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp stripe_reconciliation_payload(session, result) do
    %{
      "stripe_session" => session,
      "stripe_reconciliation" => %{
        "result" => to_string(result),
        "reconciled_at" => DateTime.utc_now(:second) |> DateTime.to_iso8601()
      }
    }
  end

  defp update_purchase_from_stripe_session(%Purchase{} = purchase, object) do
    subscription = stripe_session_subscription(purchase, object)
    amount = object["amount_total"] || purchase.amount
    currency = object["currency"] |> Params.normalize_currency() || purchase.currency

    metadata =
      purchase
      |> stripe_purchase_metadata(object)
      |> stripe_subscription_metadata(subscription)

    purchase
    |> Purchase.changeset(%{
      provider_transaction_id: object["id"] || purchase.provider_transaction_id,
      # The subscription is what a renewal's charge leads back to
      # (`purchase_from_charge_subscription/1`): its invoices carry none of the
      # checkout's metadata.
      provider_original_transaction_id:
        purchase.provider_original_transaction_id ||
          subscription_object_id(subscription) || stripe_session_subscription_id(object),
      amount: amount,
      currency: currency,
      expires_at: stripe_subscription_period_end(subscription) || purchase.expires_at,
      metadata: metadata,
      raw_provider_payload:
        stripe_payload_with_subscription(
          purchase.raw_provider_payload,
          %{"stripe_session" => object},
          subscription
        )
    })
    |> Repo.update()
    |> Payments.tap_bump({:payments, :purchase_version})
  end

  @doc false
  # A subscription as Stripe now has it, written to its purchase: the price
  # it bills (`StripePlanChange.follow/2`, which moves the purchase and its
  # row to another product), then its state and period, then its rows' end.
  @spec sync_stripe_subscription(Purchase.t(), map(), String.t()) ::
          {:ok, Purchase.t(), [Entitlement.t()]} | {:error, term()}
  def sync_stripe_subscription(%Purchase{} = purchase, subscription, result)
      when is_map(subscription) do
    with {:ok, purchase} <- StripePlanChange.follow(purchase, subscription),
         {:ok, updated} <-
           update_purchase_from_stripe_subscription(purchase, subscription, result),
         {:ok, entitlements} <-
           update_entitlements_from_stripe_subscription(updated, subscription) do
      {:ok, updated, entitlements}
    end
  end

  defp update_purchase_from_stripe_subscription(
         %Purchase{} = purchase,
         subscription,
         reconciliation_result
       )
       when is_map(subscription) do
    metadata =
      purchase
      |> stripe_purchase_metadata(%{})
      |> stripe_subscription_metadata(subscription)

    purchase
    |> Purchase.changeset(%{
      provider_original_transaction_id:
        purchase.provider_original_transaction_id || subscription_object_id(subscription),
      expires_at: stripe_subscription_period_end(subscription) || purchase.expires_at,
      metadata: metadata,
      raw_provider_payload:
        Params.merge_payload(purchase.raw_provider_payload, %{
          "stripe_subscription" => subscription,
          "stripe_subscription_reconciliation" => %{
            "result" => reconciliation_result,
            "reconciled_at" => DateTime.utc_now(:second) |> DateTime.to_iso8601()
          }
        })
    })
    |> Repo.update()
    |> Payments.tap_bump({:payments, :purchase_version})
    |> case do
      {:ok, updated} -> {:ok, Payments.preload_purchase(updated)}
      {:error, reason} -> {:error, reason}
    end
  end

  # Each write of a subscription moves its entitlements' end with it, as far
  # as the subscription has paid. Moving it to the new period end whatever the
  # status gave a renewal that failed (`past_due`, `unpaid`) the whole next
  # period free, for as long as Stripe kept the subscription. Now:
  #
  #   * trialing — the period end, and that is paid through;
  #   * active — the period end, and paid through what was paid for
  #     (`active_paid_through/4`), which the status alone does not say;
  #   * past_due — what was paid through plus the grace days
  #     (`stripe_past_due_grace_days`) while Stripe retries the card;
  #   * anything else (unpaid, incomplete, paused) — what was paid through.
  #
  # "Paid through" rides on the row (`metadata["paid_through"]`), so a second
  # past_due write does not stack a second grace on the first.
  defp update_entitlements_from_stripe_subscription(%Purchase{} = purchase, subscription)
       when is_map(subscription) do
    metadata = stripe_entitlement_subscription_metadata(subscription)

    period =
      {stripe_subscription_period_start(subscription),
       stripe_subscription_period_end(subscription)}

    purchase_id = purchase.id

    # Each row under its lock (`Payments.change_entitlement/2`), the end
    # computed from the row as it is then: a grant beside a renewal kept its
    # metadata only by luck.
    from(e in Entitlement, where: e.source_purchase_id == ^purchase_id)
    |> Repo.all()
    |> Enum.reduce_while({:ok, []}, fn entitlement, {:ok, updated_entitlements} ->
      Payments.change_entitlement(entitlement, fn
        %Entitlement{source_purchase_id: ^purchase_id} = row ->
          subscription_attrs(row, subscription["status"], period, metadata)

        _taken_over ->
          :unchanged
      end)
      |> case do
        {:ok, {%Entitlement{} = before, %Entitlement{source_purchase_id: ^purchase_id} = updated}} ->
          report_subscription_change(purchase, before, updated)
          Payments.after_entitlement_changed(updated)

          {:cont,
           {:ok, [Repo.preload(updated, [:product, :source_purchase]) | updated_entitlements]}}

        {:ok, {_before, _gone_or_taken_over}} ->
          {:cont, {:ok, updated_entitlements}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, entitlements} -> {:ok, Enum.reverse(entitlements)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp subscription_attrs(%Entitlement{} = entitlement, status, period, metadata) do
    {expires_at, paid_through} = subscription_access(entitlement, status, period)

    attrs = %{
      metadata:
        (entitlement.metadata || %{})
        |> Params.merge_payload(metadata)
        |> Params.put_if_present(
          PurchaseMetadata.paid_through(),
          Params.datetime_iso(paid_through),
          true
        )
    }

    if expires_at, do: Map.put(attrs, :expires_at, expires_at), else: attrs
  end

  # `{expires_at, paid_through}` for a subscription status; a nil
  # `expires_at` leaves the row's end as it is.
  defp subscription_access(%Entitlement{} = entitlement, status, {period_start, period_end}) do
    metadata = entitlement.metadata || %{}
    paid_through = Params.parse_datetime(metadata["paid_through"]) || entitlement.expires_at

    cond do
      # No status on the object (a bare id), or a trial, which is covered to
      # its end: Stripe's end.
      is_nil(status) or status == StripeStatus.trialing() ->
        {period_end, period_end || paid_through}

      status == StripeStatus.active() ->
        was = metadata["stripe_subscription_status"]
        {period_end, active_paid_through(was, paid_through, period_start, period_end)}

      is_nil(paid_through) ->
        {period_end, nil}

      status == "past_due" ->
        grace_end = DateTime.add(paid_through, past_due_grace_days(), :day)
        {earlier(period_end, grace_end), paid_through}

      true ->
        {earlier(period_end, paid_through), paid_through}
    end
  end

  # What an `active` subscription has paid through. Stripe moves a
  # subscription to its next period, still `active`, about an hour before it
  # charges for it, so taking that period as paid gave a renewal whose card
  # then failed the whole period: the grace days counted from the end of a
  # period nobody paid for (prod, 2026-12-30: a free month that ended on a
  # declined card kept a year). What is paid for:
  #
  #   * the period, where nothing was known before (the first write after a
  #     paid checkout), or where the subscription comes back from a status
  #     that owed (`was`: past_due, unpaid, incomplete, paused): Stripe says
  #     active again only once the latest invoice is paid;
  #   * otherwise what was paid before, and the period's start at least:
  #     Stripe would not have gone on to this period, still active, with the
  #     last one owed. The period itself is paid when its charge says so
  #     (`settle_invoice/3`).
  defp active_paid_through(_was, nil, _period_start, period_end), do: period_end

  defp active_paid_through(was, %DateTime{} = paid_through, period_start, period_end) do
    if was in [nil, StripeStatus.active(), StripeStatus.trialing()],
      do: latest(paid_through, period_start),
      else: period_end || paid_through
  end

  defp earlier(nil, other), do: other
  defp earlier(%DateTime{} = one, %DateTime{} = other), do: Enum.min([one, other], DateTime)

  defp latest(%DateTime{} = one, nil), do: one
  defp latest(%DateTime{} = one, %DateTime{} = other), do: Enum.max([one, other], DateTime)

  defp past_due_grace_days do
    case Gamend.Settings.get(Gamend.Payments.Settings, :stripe_past_due_grace_days) do
      days when is_integer(days) and days >= 0 -> days
      _unset -> 7
    end
  end

  # What changed on this write, logged and counted once: the old row is
  # compared with the new, so the webhook that repeats a change the player
  # made on the settings page counts nothing twice.
  defp report_subscription_change(
         %Purchase{} = purchase,
         %Entitlement{} = before,
         %Entitlement{} = now
       ) do
    old = before.metadata || %{}
    new = now.metadata || %{}
    status = new["stripe_subscription_status"]
    dims = [sku: (purchase.product && purchase.product.sku) || nil]

    changes =
      [
        {status == "past_due" and old["stripe_subscription_status"] != "past_due", "past_due"},
        {new["stripe_subscription_cancel_at_period_end"] == true and
           old["stripe_subscription_cancel_at_period_end"] != true, "cancel_scheduled"},
        {new["stripe_subscription_cancel_at_period_end"] == false and
           old["stripe_subscription_cancel_at_period_end"] == true, "resumed"},
        {status == StripeStatus.active() and later?(now.expires_at, before.expires_at), "renewed"}
      ]
      |> Enum.filter(&elem(&1, 0))
      |> Enum.map(&elem(&1, 1))

    Enum.each(changes, fn change ->
      Logger.info(
        "Stripe subscription #{change} subscription_id=#{new["stripe_subscription_id"]} " <>
          "purchase_id=#{purchase.id} user_id=#{purchase.user_id} expires_at=#{Params.datetime_iso(now.expires_at)}"
      )

      Counters.count("subscription." <> change, dims)
    end)
  end

  # Later by more than a day: a renewal moves the end a period on, while the
  # same period read twice (two clocks, a rounding) moves it by seconds.
  defp later?(%DateTime{} = now, %DateTime{} = before), do: DateTime.diff(now, before) > 86_400
  defp later?(_now, _before), do: false

  defp maybe_update_entitlements_from_stripe_purchase(%Purchase{} = purchase) do
    case subscription_object_id((purchase.raw_provider_payload || %{})["stripe_subscription"]) do
      nil ->
        {:ok, []}

      _subscription_id ->
        update_entitlements_from_stripe_subscription(
          purchase,
          purchase.raw_provider_payload["stripe_subscription"]
        )
    end
  end

  defp update_purchase_from_stripe_charge(%Purchase{} = purchase, object) do
    metadata = stripe_purchase_metadata(purchase, object)

    purchase
    |> Purchase.changeset(%{
      provider_original_transaction_id: object["id"] || purchase.provider_original_transaction_id,
      metadata: metadata,
      raw_provider_payload:
        Params.merge_payload(purchase.raw_provider_payload, %{
          "stripe_charge" => object
        })
    })
    |> Repo.update()
    |> Payments.tap_bump({:payments, :purchase_version})
  end

  defp stripe_reversal_status(type)
       when type in [
              StripeEvent.charge_refunded(),
              "refund.created",
              "refund.updated",
              "charge.refund.updated"
            ],
       do: PurchaseStatus.refunded()

  defp stripe_reversal_status(_type), do: PurchaseStatus.revoked()

  defp stripe_purchase_metadata(%Purchase{} = purchase, object) do
    metadata = purchase.metadata || %{}

    metadata
    |> Params.put_if_present(
      "stripe_session_id",
      object["id"],
      object["object"] == "checkout.session"
    )
    |> Params.put_if_present("stripe_payment_intent_id", object["payment_intent"], true)
    |> Params.put_if_present("stripe_charge_id", object["id"], object["object"] == "charge")
    |> Params.put_if_present(
      PurchaseMetadata.stripe_subscription_id(),
      stripe_session_subscription_id(object),
      true
    )
  end

  defp stripe_subscription_metadata(metadata, nil), do: metadata

  defp stripe_subscription_metadata(metadata, subscription) when is_map(subscription) do
    metadata
    |> Params.put_if_present(PurchaseMetadata.stripe_subscription_id(), subscription["id"], true)
    |> Params.put_if_present("stripe_subscription_status", subscription["status"], true)
    |> Params.put_if_present(
      "stripe_subscription_current_period_end",
      Params.datetime_iso(stripe_subscription_period_end(subscription)),
      true
    )
    |> Map.put(
      "stripe_subscription_cancel_at_period_end",
      subscription["cancel_at_period_end"] == true
    )
  end

  defp stripe_entitlement_subscription_metadata(subscription) when is_map(subscription) do
    %{
      "stripe_subscription_id" => subscription["id"],
      "stripe_subscription_status" => subscription["status"],
      "stripe_subscription_cancel_at_period_end" => subscription["cancel_at_period_end"] == true,
      "stripe_subscription_current_period_end" =>
        Params.datetime_iso(stripe_subscription_period_end(subscription))
    }
  end

  defp stripe_session_subscription(
         %Purchase{product: %Product{kind: ProductKind.subscription()}},
         object
       ) do
    case object["subscription"] do
      %{} = subscription ->
        subscription

      subscription_id when is_binary(subscription_id) and subscription_id != "" ->
        case Payments.stripe_adapter().retrieve_subscription(subscription_id) do
          {:ok, subscription} ->
            Params.normalize(subscription)

          {:error, reason} ->
            Logger.warning(
              "Stripe subscription retrieve failed subscription_id=#{subscription_id} reason=#{inspect(reason)}"
            )

            %{"id" => subscription_id}
        end

      _ ->
        nil
    end
  end

  defp stripe_session_subscription(_purchase, _object), do: nil

  defp stripe_session_subscription_id(%{"subscription" => %{"id" => id}}) when is_binary(id),
    do: id

  defp stripe_session_subscription_id(%{"subscription" => id}) when is_binary(id), do: id
  defp stripe_session_subscription_id(_object), do: nil

  @doc false
  def stripe_subscription_id(%Purchase{} = purchase) do
    metadata = purchase.metadata || %{}
    payload = purchase.raw_provider_payload || %{}

    candidates = [
      metadata["stripe_subscription_id"],
      stripe_session_subscription_id(payload["stripe_session"] || %{}),
      subscription_object_id(payload["stripe_subscription"]),
      purchase.provider_original_transaction_id
    ]

    case Enum.find(candidates, &stripe_subscription_id?/1) do
      nil -> {:error, :missing_stripe_subscription_id}
      subscription_id -> {:ok, subscription_id}
    end
  end

  defp subscription_object_id(%{"id" => id}) when is_binary(id), do: id
  defp subscription_object_id(_subscription), do: nil

  defp stripe_subscription_id?("sub_" <> _rest), do: true
  defp stripe_subscription_id?(_value), do: false

  defp stripe_payload_with_subscription(existing, incoming, nil),
    do: Params.merge_payload(existing, incoming)

  defp stripe_payload_with_subscription(existing, incoming, subscription)
       when is_map(subscription) do
    Params.merge_payload(existing, Map.put(incoming, "stripe_subscription", subscription))
  end

  defp stripe_subscription_period_end(nil), do: nil

  # A subscription's period is on its items (the latest, when they differ).
  defp stripe_subscription_period_end(subscription) when is_map(subscription),
    do: stripe_subscription_item_period_end(subscription)

  defp stripe_subscription_item_period_end(%{"items" => %{"data" => items}})
       when is_list(items) do
    items
    |> Enum.map(&Params.unix_seconds_to_datetime(&1["current_period_end"]))
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&DateTime.to_unix/1, fn -> nil end)
  end

  defp stripe_subscription_item_period_end(_subscription), do: nil

  # Where the period the subscription is in began (its items', the latest).
  defp stripe_subscription_period_start(%{"items" => %{"data" => items}}) when is_list(items) do
    items
    |> Enum.map(&Params.unix_seconds_to_datetime(&1["current_period_start"]))
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(&DateTime.to_unix/1, fn -> nil end)
  end

  defp stripe_subscription_period_start(_subscription), do: nil
end
