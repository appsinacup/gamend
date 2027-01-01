defmodule Gamend.Payments do
  @moduledoc """
  Payment catalog, purchase ledger, and entitlements.

  Provider-specific integrations validate or create transactions, but this
  context remains the source of truth for what a user owns inside the game.
  """

  import Ecto.Query, warn: false
  require Gamend.Payments.ProviderErrorCode, as: ProviderErrorCode
  require Logger

  use Nebulex.Caching, cache: Gamend.Cache

  alias Gamend.Accounts.User
  alias Gamend.Lock
  alias Gamend.Payments.Admin
  alias Gamend.Payments.Charges
  alias Gamend.Payments.Counters
  alias Gamend.Payments.Entitlement
  alias Gamend.Payments.Notices
  alias Gamend.Payments.Params
  alias Gamend.Payments.Product
  alias Gamend.Payments.ProviderConfig
  alias Gamend.Payments.ProviderEvent
  alias Gamend.Payments.ProviderProduct
  alias Gamend.Payments.Providers
  alias Gamend.Payments.Purchase
  alias Gamend.Payments.StoreEvents
  alias Gamend.Payments.StripeEvents
  alias Gamend.Payments.StripePlanChange
  alias Gamend.Payments.StripeRefunds
  alias Gamend.Payments.Upgrades
  alias Gamend.Repo

  require Gamend.Payments.CounterName, as: CounterName
  require Gamend.Payments.EntitlementStatus, as: EntitlementStatus
  require Gamend.Payments.PaymentEnvironment, as: PaymentEnvironment
  require Gamend.Payments.ProductKind, as: ProductKind
  require Gamend.Payments.ProviderId, as: ProviderId
  require Gamend.Payments.PurchaseMetadata, as: PurchaseMetadata
  require Gamend.Payments.PurchaseStatus, as: PurchaseStatus
  require Gamend.Payments.StripeEvent, as: StripeEvent
  require Gamend.Payments.StripeStatus, as: StripeStatus

  @fulfilled "fulfilled"
  @provider "provider"
  @error "error"
  @invalid ProviderErrorCode.invalid()

  # `grant_config["per_subject"]` of a product each purchase of which is its
  # own (`per_subject?/1`).
  @per_purchase "purchase"

  @store_validation_providers ~w(apple google steam)

  # Cached catalog/ledger reads keyed by per-entity version counters bumped on
  # every write to that table via tap_bump/2. Products/provider-products change
  # rarely (kept warm through frequent purchases); purchases have their own
  # version so a buy doesn't evict the catalog.
  defp product_version, do: Gamend.Cache.get!({:payments, :product_version}) || 1

  defp provider_product_version,
    do: Gamend.Cache.get!({:payments, :provider_product_version}) || 1

  defp purchase_version, do: Gamend.Cache.get!({:payments, :purchase_version}) || 1

  @doc false
  def tap_bump({:ok, _} = result, version_key) do
    _ = Gamend.Cache.bump_version(version_key)
    result
  end

  def tap_bump(other, _version_key), do: other

  # ---------------------------------------------------------------------------
  # Catalog
  # ---------------------------------------------------------------------------

  @spec create_product(map()) :: {:ok, Product.t()} | {:error, Ecto.Changeset.t()}
  def create_product(attrs) when is_map(attrs) do
    %Product{}
    |> Product.changeset(Params.normalize(attrs))
    |> Repo.insert()
    |> tap_bump({:payments, :product_version})
  end

  @spec update_product(Product.t(), map()) :: {:ok, Product.t()} | {:error, Ecto.Changeset.t()}
  def update_product(%Product{} = product, attrs) when is_map(attrs) do
    product
    |> Product.changeset(Params.normalize(attrs))
    |> Repo.update()
    |> tap_bump({:payments, :product_version})
  end

  @spec get_product(Ecto.UUID.t()) :: Product.t() | nil
  @decorate cacheable(
              key: {:payments, :product, product_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_product(id), do: Repo.get_uuid(Product, id)

  @spec get_product_by_sku(String.t()) :: Product.t() | nil
  def get_product_by_sku(sku) when is_binary(sku), do: Repo.get_by(Product, sku: sku)

  @spec list_products(keyword()) :: [Product.t()]
  def list_products(opts \\ []) do
    include_inactive = Keyword.get(opts, :include_inactive, false)

    Product
    |> maybe_active_only(include_inactive)
    |> order_by([p], asc: p.sku)
    |> Repo.all()
  end

  @spec create_provider_product(map()) ::
          {:ok, ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
  def create_provider_product(attrs) when is_map(attrs) do
    %ProviderProduct{}
    |> ProviderProduct.changeset(Params.normalize(attrs))
    |> Repo.insert()
    |> tap_bump({:payments, :provider_product_version})
  end

  @spec update_provider_product(ProviderProduct.t(), map()) ::
          {:ok, ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
  def update_provider_product(%ProviderProduct{} = provider_product, attrs)
      when is_map(attrs) do
    provider_product
    |> ProviderProduct.changeset(Params.normalize(attrs))
    |> Repo.update()
    |> tap_bump({:payments, :provider_product_version})
  end

  @spec get_provider_product(Ecto.UUID.t()) :: ProviderProduct.t() | nil
  @decorate cacheable(
              key: {:payments, :provider_product, provider_product_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_provider_product(id) do
    ProviderProduct
    |> Repo.get_uuid(id)
    |> preload_product()
  end

  @spec get_provider_product(String.t(), String.t()) :: ProviderProduct.t() | nil
  def get_provider_product(provider, external_id)
      when is_binary(provider) and is_binary(external_id) do
    ProviderProduct
    |> Repo.get_by(provider: provider, external_id: external_id)
    |> preload_product()
  end

  @doc """
  Active catalog entries, optionally for one provider or a list of them. Pass
  `:page` and `:page_size` for one page; without them, every entry.
  """
  @spec list_catalog(String.t() | [String.t()] | nil, keyword()) :: [ProviderProduct.t()]
  def list_catalog(provider \\ nil, opts \\ []) do
    provider
    |> catalog_query()
    |> order_by([pp, p], asc: pp.provider, asc: p.sku)
    |> preload([pp, p], product: p)
    |> maybe_page(opts)
    |> Repo.all()
  end

  @doc "Counts `list_catalog/2`'s entries."
  @spec count_catalog(String.t() | [String.t()] | nil) :: non_neg_integer()
  def count_catalog(provider \\ nil) do
    provider |> catalog_query() |> Repo.aggregate(:count)
  end

  defp catalog_query(provider) do
    query =
      from pp in ProviderProduct,
        join: p in assoc(pp, :product),
        where: pp.active == true and p.active == true

    cond do
      is_list(provider) -> from pp in query, where: pp.provider in ^provider
      is_binary(provider) and provider != "" -> from pp in query, where: pp.provider == ^provider
      true -> query
    end
  end

  # Paging is opt-in: the store page and downloads want every row.
  defp maybe_page(query, opts) do
    if Keyword.has_key?(opts, :page), do: Gamend.Query.page(query, opts), else: query
  end

  # ---------------------------------------------------------------------------
  # Purchases and fulfillment
  # ---------------------------------------------------------------------------

  # Everything a checkout request may carry. Everything else — amount, currency,
  # status, environment, expiry, order id, the provider transaction ids, the raw
  # provider payload — is ours to decide, and is dropped here.
  #
  # Both checkout controllers pass the whole request body through. With no
  # allowlist, `POST /api/v1/payments/checkout/steam` accepted `"amount": 1` and
  # a cheap `"currency"`, and Steam was asked to charge that: any product, for
  # effectively nothing, ending in a real entitlement and real hook-granted
  # currency. `expires_at` was accepted the same way, turning a subscription
  # into a permanent grant.
  @client_checkout_fields ~w(
    product_sku provider_product_id external_id quantity
    success_url cancel_url steam_id language usersession ipaddress metadata
  )

  @doc false
  def client_checkout_attrs(attrs) when is_map(attrs),
    do: Map.take(attrs, @client_checkout_fields)

  @spec create_purchase(User.t(), ProviderProduct.t(), map()) ::
          {:ok, Purchase.t()} | {:error, Ecto.Changeset.t()}
  def create_purchase(user, %ProviderProduct{} = provider_product, attrs \\ %{}) do
    user_id = user.id
    provider_product = Repo.preload(provider_product, :product)
    attrs = Params.normalize(attrs)
    quantity = Params.parse_positive_int(attrs["quantity"], 1)
    unit_amount = provider_product.unit_amount

    # NOTE: `attrs` here is trusted. The receipt-validation path
    # (`record_validated_purchase/3`) legitimately supplies amount, currency,
    # status, environment and expiry read out of a provider-signed receipt.
    # Attributes that arrive from a *client* are stripped at the checkout entry
    # points instead — see `client_checkout_attrs/1`.
    purchase_attrs =
      attrs
      |> Map.merge(%{
        "user_id" => user_id,
        "product_id" => provider_product.product_id,
        "provider_product_id" => provider_product.id,
        "provider" => provider_product.provider,
        "order_id" => attrs["order_id"] || generate_order_id(),
        "status" => attrs["status"] || PurchaseStatus.pending(),
        "quantity" => quantity,
        "currency" => attrs["currency"] || provider_product.currency,
        "amount" => attrs["amount"] || total_amount(unit_amount, quantity),
        "environment" => attrs["environment"] || ProviderConfig.environment()
      })

    %Purchase{}
    |> Purchase.changeset(purchase_attrs)
    |> Repo.insert()
    |> tap_bump({:payments, :purchase_version})
  end

  @spec get_purchase(Ecto.UUID.t()) :: Purchase.t() | nil
  @decorate cacheable(
              key: {:payments, :purchase, purchase_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_purchase(id), do: Repo.get_uuid(Purchase, id) |> preload_purchase()

  @spec get_purchase_by_order_id(String.t()) :: Purchase.t() | nil
  def get_purchase_by_order_id(order_id) when is_binary(order_id) do
    Purchase
    |> Repo.get_by(order_id: order_id)
    |> preload_purchase()
  end

  @spec get_purchase_by_provider_transaction(String.t(), String.t()) :: Purchase.t() | nil
  def get_purchase_by_provider_transaction(provider, transaction_id)
      when is_binary(provider) and is_binary(transaction_id) do
    Purchase
    |> Repo.get_by(provider: provider, provider_transaction_id: transaction_id)
    |> preload_purchase()
  end

  @doc """
  The latest purchase of the original transaction: a subscription's
  renewals each validated by the client are a purchase each, all with the
  one original id, so there may be several.
  """
  @spec get_purchase_by_provider_original_transaction(String.t(), String.t()) ::
          Purchase.t() | nil
  def get_purchase_by_provider_original_transaction(provider, transaction_id)
      when is_binary(provider) and is_binary(transaction_id) do
    # `Repo.get_by/2` raised `Ecto.MultipleResultsError` once a second renewal
    # was validated: a 500 for the player's next validation, and for every
    # store notification about the subscription after it.
    from(p in Purchase,
      where: p.provider == ^provider and p.provider_original_transaction_id == ^transaction_id,
      order_by: [desc: p.inserted_at, desc: p.id],
      limit: 1
    )
    |> Repo.one()
    |> preload_purchase()
  end

  @doc """
  A user's purchases, newest first, whatever their status. One page with
  `:page` (and `:page_size`), else the newest `:limit` (100, at most 250).
  `unpaid: false` leaves out the checkouts that ended with nothing paid.
  """
  @spec list_user_purchases(Ecto.UUID.t(), keyword()) :: [Purchase.t()]
  def list_user_purchases(user_id, opts \\ []) when is_binary(user_id) do
    user_id
    |> user_purchases_query(opts)
    |> order_by([p], desc: p.inserted_at, desc: p.id)
    |> preload([:product, :provider_product])
    |> window_purchases(opts)
    |> Repo.all()
  end

  defp user_purchases_query(user_id, opts) do
    query = from p in Purchase, where: p.user_id == ^user_id

    if Keyword.get(opts, :unpaid, true),
      do: query,
      else:
        where(
          query,
          [p],
          p.status != ^PurchaseStatus.cancelled() or not is_nil(p.purchased_at)
        )
  end

  defp window_purchases(query, opts) do
    if Keyword.has_key?(opts, :page),
      do: Gamend.Query.page(query, opts),
      else: limit(query, ^(opts |> Keyword.get(:limit, 100) |> min(250)))
  end

  @doc "Counts `list_user_purchases/2`'s purchases; takes `:unpaid`."
  @spec count_user_purchases(Ecto.UUID.t(), keyword()) :: non_neg_integer()
  def count_user_purchases(user_id, opts \\ []) when is_binary(user_id),
    do: user_id |> user_purchases_query(opts) |> Repo.aggregate(:count, :id)

  @spec fulfill_purchase(Purchase.t(), map()) :: {:ok, Purchase.t()} | {:error, term()}
  def fulfill_purchase(%Purchase{} = purchase, provider_payload \\ %{})
      when is_map(provider_payload) do
    # Durable, not just transactional: the provider has already taken the
    # player's money by the time this runs, so this commit is the one write in
    # the app that must survive a crash even when `db.postgres_synchronous_commit`
    # is `off` for everything else.
    result =
      Repo.durable_transaction(fn ->
        # Locked, so two confirmations of one purchase (a client validate and
        # the provider's webhook) cannot both see "pending" and both fulfil it.
        purchase =
          Purchase
          |> Repo.lock_rows(:update)
          |> Repo.get!(purchase.id)
          |> Repo.preload([:product, :provider_product])

        case purchase.status do
          PurchaseStatus.completed() ->
            {:ok, purchase, :already_fulfilled}

          status when status in [PurchaseStatus.refunded(), PurchaseStatus.revoked()] ->
            Repo.rollback({:not_fulfillable, status})

          _ ->
            fulfill_locked(purchase, provider_payload)
        end
      end)

    case result do
      {:ok, {:ok, purchase, :fulfilled}} ->
        after_purchase_fulfilled(purchase)
        {:ok, preload_purchase(purchase)}

      {:ok, {:ok, purchase, outcome}} when outcome in [:already_fulfilled, :test_purchase] ->
        {:ok, preload_purchase(purchase)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A store's test purchase on a production server stays as it is, granting
  # nothing, whichever path reached here: a renewal or a Play notification
  # fulfils without validating. Not an error to the store, whose notification
  # is answered as handled.
  defp fulfill_locked(%Purchase{} = purchase, provider_payload) do
    if refused_test_purchase?(purchase.environment, purchase.user_id) do
      Logger.info(
        "payments: test purchase #{purchase.id} (#{purchase.provider}, #{purchase.environment}) not fulfilled: the account is not in GAMEND_PAYMENTS_SANDBOX_ACCOUNTS"
      )

      {:ok, purchase, :test_purchase}
    else
      with {:ok, updated} <- complete_purchase(purchase, provider_payload),
           :ok <- grant_purchase(updated),
           :ok <- Charges.record_sale(updated) do
        {:ok, updated, :fulfilled}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end
  end

  @spec revoke_purchase(Purchase.t(), map()) :: {:ok, Purchase.t()} | {:error, term()}
  def revoke_purchase(%Purchase{} = purchase, attrs \\ %{}) when is_map(attrs) do
    now = DateTime.utc_now(:second)
    attrs = Params.normalize(attrs)

    # A revocation removes entitlements the player paid for; losing it to a
    # crash leaves them holding goods a refund already took back.
    Repo.durable_transaction(fn ->
      purchase =
        Purchase
        |> Repo.lock_rows(:update)
        |> Repo.get!(purchase.id)
        |> Repo.preload(:product)

      status = revoked_status(purchase.status, attrs["status"] || PurchaseStatus.revoked())
      payload = Params.merge_payload(purchase.raw_provider_payload, attrs["payload"] || %{})

      if status == purchase.status do
        # Already ended this way. One refund reaches us as several events
        # (`charge.refunded`, `refund.created`, `refund.updated`), a dispute
        # as two, a store's as a notification and the client's revalidation,
        # and each revoked again: `after_purchase_revoked` ran once per event,
        # so a host taking the bought coins back on it took them two or three
        # times, and every entitlement the purchase still sourced (one a
        # grant had renewed since) was revoked again. The event is kept as
        # evidence; nothing else changes. Decided on the row read under the
        # lock above, so of two events at once only the first ends it.
        {:ok, updated} =
          purchase
          |> Purchase.changeset(%{raw_provider_payload: payload})
          |> Repo.update()
          |> tap_bump({:payments, :purchase_version})

        {:unchanged, updated}
      else
        reason = revocation_reason(purchase, status, attrs["reason"] || "purchase_revoked")

        {:ok, updated} =
          purchase
          |> Purchase.changeset(%{
            status: status,
            revoked_at: purchase.revoked_at || now,
            # Why it ended, on the purchase itself: a dispute that is later won
            # hands back only what a dispute took (`restore_purchase/2`).
            metadata: Map.put(purchase.metadata || %{}, "revocation_reason", reason),
            raw_provider_payload: payload
          })
          |> Repo.update()
          |> tap_bump({:payments, :purchase_version})

        maybe_record_refund(updated, purchase.status, attrs)
        {:revoked, updated, revoke_entitlements_for_purchase(updated, now, reason)}
      end
    end)
    |> case do
      {:ok, {:revoked, purchase, entitlements}} ->
        # Entitlements first: the cache is evicted before the purchase hook
        # runs, so a hook asking "does this player still hold it?" gets the
        # answer after the revocation, not the cached one before it.
        Enum.each(entitlements, &after_entitlement_changed/1)
        after_purchase_revoked(purchase)
        {:ok, purchase}

      {:ok, {:unchanged, purchase}} ->
        {:ok, purchase}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Money given back on a purchase that had been paid: a refund, or a
  # revocation its caller says returned the money (`"money_returned" => true`:
  # a lost dispute, a store's refund). A revocation alone is not one: Apple's
  # `EXPIRED` and Google's expiry revoke too. A purchase never paid (failed,
  # pending) has no sale to take it from.
  defp maybe_record_refund(%Purchase{status: status} = purchase, previous, attrs)
       when previous in [PurchaseStatus.completed(), PurchaseStatus.cancelled()] do
    if status == PurchaseStatus.refunded() or
         (status == PurchaseStatus.revoked() and attrs["money_returned"] == true) do
      Charges.record_refund(purchase,
        amount: attrs["refund_amount"],
        currency: Params.normalize_currency(attrs["refund_currency"])
      )
    end

    :ok
  end

  defp maybe_record_refund(_purchase, _previous, _attrs), do: :ok

  # A refund or a lost dispute is the purchase's end. The subscription's own
  # cancellation, which a refund sets off and whose webhook can arrive after
  # the refund's, does not walk it back to "cancelled".
  defp revoked_status(current, PurchaseStatus.cancelled())
       when current in [PurchaseStatus.refunded(), PurchaseStatus.revoked()], do: current

  defp revoked_status(_current, requested), do: requested

  # The reason that ended it stays when a later event keeps the same status
  # (the subscription's deletion after its dispute): it is what a won dispute
  # is checked against.
  defp revocation_reason(
         %Purchase{status: status, metadata: %{"revocation_reason" => kept}},
         status,
         _new
       )
       when is_binary(kept),
       do: kept

  defp revocation_reason(_purchase, _status, reason), do: reason

  @doc """
  Hand a purchase back after a dispute the seller won: the purchase completes
  again and its entitlements are active again, with the end they had. Only a
  purchase a dispute revoked (`metadata["revocation_reason"]` a
  `charge.dispute.*` event) — a refund is final. `{:ok, :unchanged}` for any
  other.
  """
  @spec restore_purchase(Purchase.t(), map()) ::
          {:ok, Purchase.t()} | {:ok, :unchanged} | {:error, term()}
  def restore_purchase(%Purchase{} = purchase, payload \\ %{}) when is_map(payload) do
    Repo.durable_transaction(fn ->
      purchase =
        Purchase
        |> Repo.lock_rows(:update)
        |> Repo.get!(purchase.id)
        |> Repo.preload(:product)

      if disputed?(purchase) do
        {:ok, updated} =
          purchase
          |> Purchase.changeset(%{
            status: PurchaseStatus.completed(),
            revoked_at: nil,
            # `disputed?/1` matched the reason inside it, so it is a map.
            metadata:
              purchase.metadata
              |> Map.delete("revocation_reason")
              |> Map.put("restored_at", DateTime.utc_now(:second) |> DateTime.to_iso8601()),
            raw_provider_payload: Params.merge_payload(purchase.raw_provider_payload, payload)
          })
          |> Repo.update()
          |> tap_bump({:payments, :purchase_version})

        :ok = Charges.drop_refund(updated)
        {updated, restore_entitlements_for_purchase(updated)}
      else
        :unchanged
      end
    end)
    |> case do
      {:ok, {purchase, entitlements}} ->
        Enum.each(entitlements, &after_entitlement_changed/1)
        Gamend.Broadcast.publish("user:#{purchase.user_id}", {:purchase_updated, purchase})
        log_purchase("restored", purchase)
        Counters.count("purchase.restored", purchase_dims(purchase))
        {:ok, preload_purchase(purchase)}

      {:ok, :unchanged} ->
        {:ok, :unchanged}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A subscription's dispute cancelled the subscription, so there is no
  # running plan to hand back: only a one-off purchase is restored.
  defp disputed?(%Purchase{
         status: PurchaseStatus.revoked(),
         product: %Product{kind: kind},
         metadata: %{"revocation_reason" => reason}
       })
       when kind != ProductKind.subscription() and is_binary(reason),
       do: String.starts_with?(reason, "charge.dispute")

  defp disputed?(_purchase), do: false

  defp restore_entitlements_for_purchase(%Purchase{} = purchase) do
    change_purchase_rows(purchase, fn entitlement ->
      %{
        status: EntitlementStatus.active(),
        revoked_at: nil,
        metadata: Map.delete(entitlement.metadata || %{}, "revocation_reason")
      }
    end)
  end

  # ---------------------------------------------------------------------------
  # Store receipt validation
  # ---------------------------------------------------------------------------

  @spec validate_store_purchase(User.t(), String.t(), map()) ::
          {:ok, %{purchase: Purchase.t(), seen_before: boolean()}} | {:error, term()}
  def validate_store_purchase(%User{} = user, provider, attrs)
      when provider in @store_validation_providers and is_map(attrs) do
    attrs = with_subscription_flag(provider, attrs)

    with {:ok, validation} <- provider_adapter(provider).validate_purchase(user, attrs),
         validation <- Params.normalize(validation),
         {:ok, external_id} <- Params.required_value(validation, "product_id"),
         {:ok, transaction_id} <- Params.required_value(validation, "transaction_id"),
         %ProviderProduct{} = provider_product <- get_provider_product(provider, external_id) do
      validation = name_receipt(validation, provider_product.product, transaction_id)

      # An early refusal only, before the `before_purchase` hook: the check
      # that decides is repeated under the receipt's lock, with the insert.
      case receipt_claim(user, provider, transaction_id, validation) do
        {:seen, purchase} ->
          seen_receipt(purchase, validation)

        {:error, reason} ->
          {:error, reason}

        :unclaimed ->
          with :ok <- ensure_store_receipt_allowed(user, provider_product, validation) do
            create_validated_store_purchase(user, provider_product, transaction_id, validation)
          end
      end
      |> acknowledge_granted(provider, validation)
    else
      nil -> {:error, :provider_product_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  # The subject of a product sold once per purchase: the receipt's own, the
  # same however often it is validated. A digest, as a Play token is longer
  # than an entitlement's key may be.
  defp name_receipt(validation, %Product{} = product, transaction_id) do
    if per_subject(product) == @per_purchase do
      digest = :crypto.hash(:sha256, "#{validation["product_id"]}:#{transaction_id}")
      subject = digest |> binary_part(0, 16) |> Base.encode16(case: :lower)
      Map.put(validation, "metadata", %{"subject" => subject})
    else
      validation
    end
  end

  # The store is told once the purchase is granted, never before (Play's
  # acknowledgement): one refused here stays unacknowledged, and Play refunds
  # it.
  defp acknowledge_granted(
         {:ok, %{purchase: %Purchase{status: PurchaseStatus.completed()}}} = result,
         provider,
         validation
       ) do
    adapter = provider_adapter(provider)

    if Code.ensure_loaded?(adapter) and function_exported?(adapter, :acknowledge, 1),
      do: adapter.acknowledge(validation)

    result
  end

  defp acknowledge_granted(result, _provider, _validation), do: result

  # A store has charged for a receipt before it reaches us, so "already
  # owned" refuses only a second purchase that has nothing to do with the
  # plan the user holds the key by. One that carries that plan on goes
  # through: a renewal (the same original transaction, which the app
  # validates as it is delivered), a plan change Play minted a new token for
  # (`linked_purchase_token`), or a longer plan (lifetime over a monthly).
  # Refused, each took the money and gave nothing.
  defp ensure_store_receipt_allowed(
         user,
         %ProviderProduct{product: product} = provider_product,
         validation
       ) do
    if carries_on_held_plan?(user.id, product, validation) do
      with :ok <- ensure_single_ownership_quantity(product, validation) do
        ensure_game_allows_purchase(user, product)
      end
    else
      with {:error, :purchase_already_in_progress} <-
             ensure_checkout_allowed(user, provider_product, validation) do
        ensure_receipt_outranks_checkout(user, provider_product, validation)
      end
    end
  end

  # A checkout still open has taken no money and the store has, so it never
  # holds a receipt up. A Stripe one is closed first, or the buyer could pay
  # for the same thing twice; one paid meanwhile is fulfilled as it closes,
  # and the receipt is then refused as `:already_owned`.
  defp ensure_receipt_outranks_checkout(
         user,
         %ProviderProduct{product: product} = provider_product,
         validation
       ) do
    key = entitlement_key(product, subject(validation["metadata"]))
    StripeEvents.release_stripe_checkouts(user.id, key)

    with {:error, :purchase_already_in_progress} <-
           ensure_checkout_allowed(user, provider_product, validation) do
      ensure_game_allows_purchase(user, product)
    end
  end

  defp carries_on_held_plan?(user_id, %Product{kind: kind} = product, validation)
       when kind in [ProductKind.entitlement(), ProductKind.subscription()] do
    with false <- per_subject?(product),
         %Purchase{} = held <-
           Upgrades.holding_purchase(user_id, product_entitlement_key(product)) do
      held_by = held.provider_original_transaction_id

      (is_binary(held_by) and held_by != "" and
         held_by in [validation["original_transaction_id"], validation["linked_purchase_token"]]) or
        Upgrades.longer?(product, held.product)
    else
      _ -> false
    end
  end

  defp carries_on_held_plan?(_user_id, _product, _validation), do: false

  # A client that sends only a token and the product id (Play's own purchase
  # shape) still has a subscription checked as one: the product row says what
  # it is. Without this, Play subscriptions went to the one-time products API,
  # which refuses their tokens.
  defp with_subscription_flag(provider, attrs) do
    attrs = Params.normalize(attrs)
    product_id = attrs["product_id"] || attrs["productId"] || attrs["sku"]

    with external_id when is_binary(external_id) and external_id != "" <- product_id,
         %ProviderProduct{product: %Product{kind: ProductKind.subscription()}} <-
           get_provider_product(provider, external_id) do
      Map.put(attrs, "subscription", true)
    else
      _ -> attrs
    end
  end

  # Who holds a receipt already: this user (`{:seen, purchase}`), another
  # (`:receipt_already_used`), or nobody.
  #
  # The *original* transaction id is checked too. Deduping on
  # `transaction_id` alone is enough for a one-time purchase, but a
  # subscription mints a fresh transaction id at every renewal — so user B
  # could take user A's receipt, wait for the next renewal, and validate it
  # as a brand-new purchase. The original id is stable across the whole
  # subscription. A user's own renewals share it, so only another user's
  # purchase of it refuses.
  defp receipt_claim(%User{id: user_id}, provider, transaction_id, validation) do
    case get_purchase_by_provider_transaction(provider, transaction_id) do
      %Purchase{user_id: ^user_id} = purchase ->
        {:seen, purchase}

      %Purchase{} ->
        {:error, :receipt_already_used}

      nil ->
        if original_held_by_another?(user_id, provider, validation["original_transaction_id"]),
          do: {:error, :receipt_already_used},
          else: :unclaimed
    end
  end

  defp original_held_by_another?(user_id, provider, original)
       when is_binary(original) and original != "" do
    Repo.exists?(
      from p in Purchase,
        where:
          p.provider == ^provider and p.provider_original_transaction_id == ^original and
            p.user_id != ^user_id
    )
  end

  defp original_held_by_another?(_user_id, _provider, _original), do: false

  # The lock a receipt's claim is decided under: its subscription's original
  # transaction when it has one (every renewal of it, whoever sends it), else
  # the transaction itself.
  defp receipt_lock_key(provider, transaction_id, validation) do
    case validation["original_transaction_id"] do
      original when is_binary(original) and original != "" -> "#{provider}:#{original}"
      _none -> "#{provider}:#{transaction_id}"
    end
  end

  # ---------------------------------------------------------------------------
  # Stripe
  # ---------------------------------------------------------------------------

  @doc delegate_to: {StripeEvents, :create_stripe_checkout, 3}
  defdelegate create_stripe_checkout(user, attrs, opts \\ []), to: StripeEvents

  @doc delegate_to: {StripeEvents, :handle_stripe_webhook, 2}
  defdelegate handle_stripe_webhook(raw_body, signature), to: StripeEvents

  @doc delegate_to: {StripeEvents, :reconcile_stripe_purchase, 1}
  defdelegate reconcile_stripe_purchase(purchase), to: StripeEvents

  @doc delegate_to: {StripeEvents, :cancel_stripe_subscription_at_period_end, 2}
  defdelegate cancel_stripe_subscription_at_period_end(user, entitlement_id), to: StripeEvents

  @doc delegate_to: {StripeEvents, :resume_stripe_subscription, 2}
  defdelegate resume_stripe_subscription(user, entitlement_id), to: StripeEvents

  @doc delegate_to: {StripePlanChange, :change_stripe_subscription, 4}
  defdelegate change_stripe_subscription(user, entitlement_id, provider_product, opts \\ []),
    to: StripePlanChange

  @doc delegate_to: {StripeEvents, :stripe_customer_id, 1}
  defdelegate stripe_customer_id(user), to: StripeEvents

  @doc delegate_to: {StripeEvents, :create_stripe_billing_portal, 2}
  defdelegate create_stripe_billing_portal(user, return_url), to: StripeEvents

  @doc delegate_to: {StripeRefunds, :refund_stripe_purchase, 2}
  defdelegate refund_stripe_purchase(user, purchase_id), to: StripeRefunds

  @doc delegate_to: {StripeRefunds, :admin_refund_stripe_purchase, 1}
  defdelegate admin_refund_stripe_purchase(purchase_id), to: StripeRefunds

  @doc delegate_to: {StripeRefunds, :refundable?, 2}
  defdelegate stripe_refundable?(purchase, now \\ DateTime.utc_now(:second)),
    to: StripeRefunds,
    as: :refundable?

  @doc delegate_to: {StripeRefunds, :admin_refundable?, 1}
  defdelegate admin_stripe_refundable?(purchase), to: StripeRefunds, as: :admin_refundable?

  @doc delegate_to: {StripeRefunds, :refund_window_days, 0}
  defdelegate refund_window_days(), to: StripeRefunds

  # ---------------------------------------------------------------------------
  # Steam
  # ---------------------------------------------------------------------------

  @spec create_steam_checkout(User.t(), map()) ::
          {:ok,
           %{
             purchase: Purchase.t(),
             provider_transaction_id: String.t() | nil,
             steam_url: String.t() | nil
           }}
          | {:error, term()}
  def create_steam_checkout(%User{} = user, attrs) when is_map(attrs) do
    attrs =
      attrs
      |> Params.normalize()
      |> client_checkout_attrs()
      |> Map.put("order_id", generate_steam_order_id())

    with_checkout_lock(user, fn -> open_steam_checkout(user, attrs) end)
  end

  defp open_steam_checkout(%User{} = user, attrs) do
    with {:ok, provider_product} <- resolve_provider_product(ProviderId.steam(), attrs),
         :ok <- ensure_checkout_allowed(user, provider_product, attrs),
         {:ok, purchase} <- create_purchase(user, provider_product, attrs) do
      case provider_adapter(ProviderId.steam()).init_transaction(
             purchase,
             provider_product,
             attrs
           ) do
        {:ok, result} ->
          with {:ok, updated_purchase} <- mark_steam_purchase_requires_action(purchase, result) do
            params = steam_response_params(result)
            Counters.count(CounterName.checkout_opened(), purchase_dims(updated_purchase))

            {:ok,
             %{
               purchase: updated_purchase,
               provider_transaction_id: params["transid"],
               steam_url: params["steamurl"]
             }}
          end

        {:error, reason} ->
          mark_purchase_failed(purchase, "steam_checkout_session_failed", reason)
          {:error, reason}
      end
    else
      {:error, reason} ->
        count_checkout_refused(ProviderId.steam(), reason)
        {:error, reason}
    end
  end

  @doc false
  # One checkout per player at a time. Without it a double-click ran the
  # one-open-checkout check twice before either purchase existed, and both
  # sessions could be paid: two subscriptions for one entitlement, the second
  # taking the row over while the first kept charging. Node-local, like
  # `StripeRefunds`; the window it closes is milliseconds wide.
  def with_checkout_lock(%User{id: user_id}, fun) when is_function(fun, 0),
    do: Lock.Local.trans({__MODULE__, :checkout, user_id}, fun)

  @doc false
  def count_checkout_refused(provider, reason) do
    Counters.count("checkout.refused", provider: provider, reason: provider_error_code(reason))
  end

  @spec finalize_steam_purchase(User.t(), map()) ::
          {:ok, %{purchase: Purchase.t()}} | {:error, term()}
  def finalize_steam_purchase(%User{} = user, attrs) when is_map(attrs) do
    attrs = Params.normalize(attrs)

    with {:ok, order_id} <- Params.required_value(attrs, "order_id"),
         %Purchase{provider: ProviderId.steam(), user_id: user_id} = purchase
         when user_id == user.id <-
           get_purchase_by_order_id(order_id),
         {:ok, validation} <-
           provider_adapter(ProviderId.steam()).finalize_transaction(purchase, attrs),
         validation <- Params.normalize(validation),
         {:ok, updated} <- update_purchase_from_validation(purchase, validation),
         {:ok, final_purchase} <- apply_validated_status(updated, validation) do
      {:ok, %{purchase: final_purchase}}
    else
      nil -> {:error, :purchase_not_found}
      %Purchase{} -> {:error, :purchase_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # Provider webhooks
  # ---------------------------------------------------------------------------

  @doc delegate_to: {StoreEvents, :handle_google_webhook, 2}
  defdelegate handle_google_webhook(raw_body, authorization_header), to: StoreEvents

  @doc delegate_to: {StoreEvents, :handle_apple_webhook, 1}
  defdelegate handle_apple_webhook(raw_body), to: StoreEvents

  # ---------------------------------------------------------------------------
  # Entitlements
  # ---------------------------------------------------------------------------

  @doc """
  The user's entitlements, by key: active ones only unless
  `include_inactive: true`. Pass `:page` and `:page_size` for one page.
  """
  @spec list_user_entitlements(Ecto.UUID.t(), keyword()) :: [Entitlement.t()]
  def list_user_entitlements(user_id, opts \\ []) when is_binary(user_id) do
    user_id
    |> entitlements_query(opts)
    |> order_by([e], asc: e.key)
    |> preload([:product, :source_purchase])
    |> maybe_page(opts)
    |> Repo.all()
  end

  @doc "Counts `list_user_entitlements/2`'s entitlements; takes `:include_inactive`."
  @spec count_user_entitlements(Ecto.UUID.t(), keyword()) :: non_neg_integer()
  def count_user_entitlements(user_id, opts \\ []) when is_binary(user_id) do
    user_id |> entitlements_query(opts) |> Repo.aggregate(:count)
  end

  defp entitlements_query(user_id, opts) do
    query = from e in Entitlement, where: e.user_id == ^user_id

    if Keyword.get(opts, :include_inactive, false) do
      query
    else
      now = DateTime.utc_now(:second)

      from e in query,
        where:
          e.status == ^EntitlementStatus.active() and
            (is_nil(e.expires_at) or e.expires_at > ^now)
    end
  end

  @doc """
  Whether the user holds `key` right now: an active row with no end, or an end
  still ahead.

  Answered from `entitlement_rows/1`, so a page asking about several keys (a
  paid plan and its trial, on every render) costs one query between changes.
  """
  @spec has_entitlement?(Ecto.UUID.t(), String.t()) :: boolean()
  def has_entitlement?(user_id, key) when is_binary(user_id) and is_binary(key) do
    now = DateTime.utc_now(:second)

    user_id
    |> entitlement_rows()
    |> Enum.any?(fn {row_key, status, expires_at} ->
      row_key == key and status == EntitlementStatus.active() and
        (is_nil(expires_at) or DateTime.compare(expires_at, now) == :gt)
    end)
  end

  # Every one of the user's entitlement rows as `{key, status, expires_at}` —
  # a handful at most — cached in `Gamend.Cache` and evicted by
  # `after_entitlement_changed/1`, which every write calls (grants, purchases,
  # revocations, Stripe renewals). Whether a row is active is decided at read
  # time against the clock, so one that expires while cached stops counting on
  # the second it ends. Inside a transaction the cache is skipped both ways: a
  # read there may see a write a rollback would undo.
  defp entitlement_rows(user_id) do
    if Repo.in_transaction?() do
      read_entitlement_rows(user_id)
    else
      Gamend.Cache.cached(entitlements_key(user_id), [ttl: Gamend.Cache.ttl()], fn ->
        read_entitlement_rows(user_id)
      end)
    end
  end

  defp read_entitlement_rows(user_id) do
    Repo.all(
      from e in Entitlement,
        where: e.user_id == ^user_id,
        select: {e.key, e.status, e.expires_at}
    )
  end

  defp entitlements_key(user_id), do: {:payments, :entitlements, user_id}

  @doc """
  Grant an entitlement without a purchase: a trial, a contributor's reward,
  a support gesture. Upserts the one `(user, key)` row.

  Never shortens what the user already has: an active row with no end (a
  lifetime purchase) keeps no end, and an active row ending later than
  `:expires_at` keeps its later end. A row a purchase created keeps its
  `source_purchase_id`, so its provider sync still finds it.

  Options: `:expires_at` (a `DateTime`, `nil` for no end), `:metadata` (a map
  merged into the row's, e.g. `%{"source" => "trial", "granted_by" => id}`).
  A `"title"` in it names the grant on the owner's Payments tab, which has
  no product's title to show. `notify: true` tells the owner
  (`Gamend.Payments.Notices`); by default a grant says nothing.
  """
  @spec grant_entitlement(Ecto.UUID.t(), String.t(), keyword()) ::
          {:ok, Entitlement.t()} | {:error, term()}
  def grant_entitlement(user_id, key, opts \\ [])
      when is_binary(user_id) and is_binary(key) do
    requested = Keyword.get(opts, :expires_at)
    write_grant(user_id, key, fn _existing, _now -> {:ok, requested} end, opts)
  end

  # A grant's read-modify-write, under the row's lock (`with_entitlement_lock/3`).
  # The row was read with no lock at all: two grants at once both saw the end
  # it had, and the one that wrote last set its own, so a 30-day trial landing
  # beside a year's reward could shorten the year; with no row yet, the second
  # insert failed on the unique index. `expiry` answers the end asked for from
  # the row as it is under the lock (`{:ok, end}`), or refuses (`{:error, _}`).
  defp write_grant(user_id, key, expiry, opts) do
    now = DateTime.utc_now(:second)
    extra = Keyword.get(opts, :metadata, %{})

    with_entitlement_lock(user_id, key, fn ->
      existing = Repo.get_by(Entitlement, user_id: user_id, key: key)

      case expiry.(existing, now) do
        {:ok, requested} -> upsert_grant(existing, user_id, key, requested, extra, now)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, entitlement} ->
        after_entitlement_changed(entitlement)
        if Keyword.get(opts, :notify, false), do: Notices.entitlement_given(entitlement)
        {:ok, entitlement}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # race-safe: only called by write_grant/4, inside the row's lock.
  defp upsert_grant(existing, user_id, key, requested, extra, now) do
    attrs = %{
      user_id: user_id,
      key: key,
      status: EntitlementStatus.active(),
      starts_at: (existing && existing_active?(existing, now) && existing.starts_at) || now,
      expires_at: granted_expiry(existing, requested, now),
      revoked_at: nil,
      metadata: Map.merge((existing && existing.metadata) || %{}, extra)
    }

    case (existing || %Entitlement{})
         |> Entitlement.changeset(attrs)
         |> Repo.insert_or_update() do
      {:ok, entitlement} -> entitlement
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  @doc """
  End a granted entitlement now: a trial cut short, a reward taken back.
  The one `(user, key)` row turns `revoked` at once, its `metadata` merged
  with `:metadata` (e.g. `%{"revocation_reason" => "upgraded"}`); the row
  stays, so `entitlement_ever?/2` still answers true. A grant afterwards
  makes it active again.

  A row a purchase made answers `{:error, :purchased}`: its purchase ends it
  (`revoke_purchase/2`), or the provider's next sync would bring it back.
  No row answers `{:error, :entitlement_not_found}`.
  """
  @spec revoke_entitlement(Ecto.UUID.t(), String.t(), keyword()) ::
          {:ok, Entitlement.t()} | {:error, term()}
  def revoke_entitlement(user_id, key, opts \\ [])
      when is_binary(user_id) and is_binary(key) do
    now = DateTime.utc_now(:second)
    extra = Keyword.get(opts, :metadata, %{})

    with_entitlement_lock(user_id, key, fn ->
      case Repo.get_by(Entitlement, user_id: user_id, key: key) do
        nil ->
          Repo.rollback(:entitlement_not_found)

        %Entitlement{source_purchase_id: nil} = existing ->
          existing
          |> Entitlement.changeset(%{
            status: EntitlementStatus.revoked(),
            revoked_at: existing.revoked_at || now,
            metadata: Map.merge(existing.metadata || %{}, extra)
          })
          |> Repo.update()
          |> case do
            {:ok, entitlement} -> entitlement
            {:error, changeset} -> Repo.rollback(changeset)
          end

        %Entitlement{} ->
          Repo.rollback(:purchased)
      end
    end)
    |> case do
      {:ok, entitlement} ->
        after_entitlement_changed(entitlement)
        {:ok, entitlement}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Give an entitlement `days` more: after its end while it is still running,
  from now once it has ended or been revoked, which makes it active again. A
  trial lengthened by support, a reward renewed.

  Only a granted row with an end (`entitlement_extendable?/1`). A row a
  purchase made answers `{:error, :purchased}`, since its provider's next sync
  would set the end back; a row with no end, `{:error, :no_end}`; no row,
  `{:error, :entitlement_not_found}`.

  Options: `:metadata`, a map merged into the row's (`%{"extended_by" => id}`);
  `:notify`, as for `grant_entitlement/3`.
  """
  @spec extend_entitlement(Ecto.UUID.t(), pos_integer(), keyword()) ::
          {:ok, Entitlement.t()} | {:error, term()}
  def extend_entitlement(id, days, opts \\ [])
      when is_binary(id) and is_integer(days) and days > 0 do
    # Read here only for the row's user and key, which name its lock; the end
    # is computed from the row as it is under the lock. Computed before it,
    # two extends of +30 days both started from the same end and gave +30.
    case Repo.get(Entitlement, id) do
      nil ->
        {:error, :entitlement_not_found}

      %Entitlement{user_id: user_id, key: key} ->
        write_grant(user_id, key, &extended_end(&1, id, days, &2), opts)
    end
  end

  defp extended_end(%Entitlement{id: id} = existing, id, days, now) do
    cond do
      is_binary(existing.source_purchase_id) ->
        {:error, :purchased}

      is_nil(existing.expires_at) ->
        {:error, :no_end}

      true ->
        from = if existing_active?(existing, now), do: existing.expires_at, else: now
        {:ok, DateTime.add(from, days, :day)}
    end
  end

  # Gone, or another row under the key now (deleted and granted again).
  defp extended_end(_existing, _id, _days, _now), do: {:error, :entitlement_not_found}

  @doc "Whether `extend_entitlement/3` can give `entitlement` more time."
  @spec entitlement_extendable?(Entitlement.t()) :: boolean()
  def entitlement_extendable?(%Entitlement{source_purchase_id: nil, expires_at: %DateTime{}}),
    do: true

  def entitlement_extendable?(%Entitlement{}), do: false

  # The one `(user, key)` row's read-modify-write: a grant, and a purchase
  # taking the row over at fulfilment, which runs it inside the fulfilment's
  # own transaction (the lock is then held until that commits).
  defp with_entitlement_lock(user_id, key, fun),
    do: Lock.serialize(ProductKind.entitlement(), "#{user_id}:#{key}", fun)

  @doc false
  # Several of one user's rows at once (a plan change moves a row from one key
  # to another), locked in key order so two callers cannot take them crosswise.
  @spec with_entitlement_locks(Ecto.UUID.t(), [String.t()], (-> result)) ::
          {:ok, result} | {:error, term()}
        when result: term()
  def with_entitlement_locks(user_id, keys, fun) when is_binary(user_id) and is_list(keys) do
    keys
    |> Enum.uniq()
    |> Enum.sort()
    |> nest_entitlement_locks(user_id, fun)
  end

  defp nest_entitlement_locks([], _user_id, fun), do: Gamend.AfterCommit.transaction(fun)
  defp nest_entitlement_locks([key], user_id, fun), do: with_entitlement_lock(user_id, key, fun)

  defp nest_entitlement_locks([key | rest], user_id, fun) do
    with_entitlement_lock(user_id, key, fn ->
      case nest_entitlement_locks(rest, user_id, fun) do
        {:ok, result} -> result
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc false
  # Every change to an existing row that is not a grant (a purchase revoked or
  # restored, a subscription's renewal) goes through here: under the row's lock,
  # on the row as it is now, so a grant landing at the same moment keeps what
  # it wrote. `fun` answers the attrs to write, or `:unchanged`. A row that
  # changed hands since it was read (a guest's merged into an account) is
  # followed once, under its new owner's lock. Answers the row as it was under
  # the lock and as it is after, `{nil, nil}` for a row gone.
  @spec change_entitlement(Entitlement.t(), (Entitlement.t() -> map() | :unchanged)) ::
          {:ok, {Entitlement.t() | nil, Entitlement.t() | nil}} | {:error, term()}
  def change_entitlement(%Entitlement{} = read, fun) when is_function(fun, 1),
    do: change_entitlement(read, fun, 2)

  defp change_entitlement(%Entitlement{id: id, user_id: user_id, key: key}, fun, attempts) do
    with_entitlement_lock(user_id, key, fn ->
      case Repo.get(Entitlement, id) do
        nil -> {nil, nil}
        %Entitlement{user_id: ^user_id, key: ^key} = row -> {row, write_change(row, fun)}
        %Entitlement{} = moved -> {:moved, moved}
      end
    end)
    |> case do
      {:ok, {:moved, moved}} when attempts > 1 -> change_entitlement(moved, fun, attempts - 1)
      {:ok, {:moved, moved}} -> {:ok, {moved, moved}}
      other -> other
    end
  end

  # race-safe: only called by change_entitlement/3, inside the row's lock.
  defp write_change(%Entitlement{} = row, fun) do
    case fun.(row) do
      :unchanged ->
        row

      attrs when is_map(attrs) ->
        case row |> Entitlement.changeset(attrs) |> Repo.update() do
          {:ok, updated} -> updated
          {:error, changeset} -> Repo.rollback(changeset)
        end
    end
  end

  @doc """
  Hand everything `from_id` bought to `to_id`: its purchases, and the
  entitlement rows they made. A guest's, when it signs in to an account it
  already has (`Gamend.Accounts.GuestMerge`), before the guest is deleted:
  the delete would take the rows with it, leave the purchases with no owner and
  cancel their subscriptions (`DeletedAccountSubscriptions`).

  A key both hold keeps the row that lasts longer (an active one over an ended
  one, no end over any end, the later end); on a tie the account's. When the
  guest's wins, the account's row takes over its purchase, end and status, and
  keeps its own notes (`carried_metadata/1`); when the account's wins, the
  guest's row stays to go with the guest. Running it twice moves nothing twice.
  Answers the account's rows that changed.
  """
  @spec move_purchases(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, [Entitlement.t()]} | {:error, term()}
  def move_purchases(from_id, to_id)
      when is_binary(from_id) and is_binary(to_id) and from_id != to_id do
    now = DateTime.utc_now(:second)

    # The purchases first: a fulfilment of one of them running now holds its
    # row (`FOR UPDATE`) and this waits for it, so its entitlement is written
    # before the rows below are read; one that starts after reads the new owner.
    Repo.durable_transaction(fn ->
      {moved, _} =
        Repo.update_all(from(p in Purchase, where: p.user_id == ^from_id),
          set: [user_id: to_id, updated_at: now]
        )

      changed =
        from(e in Entitlement,
          where: e.user_id == ^from_id and not is_nil(e.source_purchase_id)
        )
        |> Repo.all()
        # Sorted here, as `with_entitlement_locks/3` does: the database's
        # collation orders keys its own way.
        |> Enum.sort_by(& &1.key)
        |> Enum.flat_map(&move_purchase_row(&1, to_id, now))

      {moved, changed}
    end)
    |> case do
      {:ok, {moved, changed}} ->
        if moved > 0, do: Gamend.Cache.bump_version({:payments, :purchase_version})
        _ = Gamend.Cache.invalidate(entitlements_key(from_id))
        Enum.each(changed, &after_entitlement_changed/1)
        {:ok, changed}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Both users' rows of the key, locked in a fixed order (by user id) so a
  # merge and a grant to either cannot take them crosswise.
  defp move_purchase_row(%Entitlement{key: key} = guest_row, to_id, now) do
    [first, second] = Enum.sort([guest_row.user_id, to_id])

    {:ok, changed} =
      with_entitlement_lock(first, key, fn ->
        {:ok, changed} =
          with_entitlement_lock(second, key, fn ->
            case Repo.get(Entitlement, guest_row.id) do
              %Entitlement{user_id: from_id} = row when from_id == guest_row.user_id ->
                take_over(row, Repo.get_by(Entitlement, user_id: to_id, key: key), to_id, now)

              _gone_or_moved ->
                []
            end
          end)

        changed
      end)

    changed
  end

  # race-safe: only called by move_purchase_row/3, under both rows' locks.
  defp take_over(%Entitlement{} = row, nil, to_id, _now) do
    [row |> Entitlement.changeset(%{user_id: to_id}) |> Repo.update!()]
  end

  defp take_over(%Entitlement{} = row, %Entitlement{} = held, _to_id, now) do
    if lasts_longer?(row, held, now) do
      Repo.delete!(row)

      [
        held
        |> Entitlement.changeset(%{
          product_id: row.product_id,
          source_purchase_id: row.source_purchase_id,
          status: row.status,
          starts_at: row.starts_at,
          expires_at: row.expires_at,
          revoked_at: row.revoked_at,
          metadata: Map.merge(carried_metadata(held.metadata), row.metadata || %{})
        })
        |> Repo.update!()
      ]
    else
      []
    end
  end

  # Whether `row` outlasts `held`: active beats ended, no end beats any end,
  # then the later end. A tie is `held`'s.
  defp lasts_longer?(row, held, now) do
    cond do
      not existing_active?(row, now) -> false
      not existing_active?(held, now) -> true
      is_nil(held.expires_at) -> false
      is_nil(row.expires_at) -> true
      true -> DateTime.after?(row.expires_at, held.expires_at)
    end
  end

  # The later of what the user holds (while it is still active) and what is
  # granted; no end beats any end.
  defp granted_expiry(nil, requested, _now), do: requested

  defp granted_expiry(%Entitlement{} = existing, requested, now) do
    cond do
      not existing_active?(existing, now) -> requested
      is_nil(existing.expires_at) -> nil
      is_nil(requested) -> nil
      DateTime.compare(existing.expires_at, requested) == :gt -> existing.expires_at
      true -> requested
    end
  end

  defp existing_active?(%Entitlement{status: EntitlementStatus.active(), expires_at: nil}, _now),
    do: true

  defp existing_active?(
         %Entitlement{status: EntitlementStatus.active(), expires_at: %DateTime{} = at},
         now
       ),
       do: DateTime.compare(at, now) == :gt

  defp existing_active?(_entitlement, _now), do: false

  @doc """
  Whether the user has EVER held `key`, active or not. What a once-per-account
  grant (a trial) checks, since the row outlives its end.
  """
  @spec entitlement_ever?(Ecto.UUID.t(), String.t()) :: boolean()
  def entitlement_ever?(user_id, key) when is_binary(user_id) and is_binary(key) do
    user_id |> entitlement_rows() |> Enum.any?(fn {row_key, _, _} -> row_key == key end)
  end

  @doc "The user's `key` row, active or not, or `nil`."
  @spec get_user_entitlement_by_key(Ecto.UUID.t(), String.t()) :: Entitlement.t() | nil
  def get_user_entitlement_by_key(user_id, key) when is_binary(user_id) and is_binary(key),
    do: Repo.get_by(Entitlement, user_id: user_id, key: key)

  @spec product_entitlement_key(Product.t()) :: String.t()
  def product_entitlement_key(%Product{grant_config: config, sku: sku}) do
    config = config || %{}
    config["entitlement_key"] || config[:entitlement_key] || sku
  end

  @doc """
  Whether a product is sold once per subject rather than once per user
  (`grant_config["per_subject"]`): a subscription per hosted server, a pass
  per character. Its entitlement is `"<key>:<subject>"`, the subject being
  the purchase's `metadata["subject"]`, so one user may hold it for several
  subjects. Plan upgrades (`Upgrades`) never apply to one.

  `"per_subject": "purchase"` is a product whose every purchase is its own (a
  gift bought for a friend, again and again). A checkout still names the
  subject; an app store's receipt names none, so the server makes one from
  the receipt.
  """
  @spec per_subject?(Product.t()) :: boolean()
  def per_subject?(%Product{} = product), do: per_subject(product) in [true, @per_purchase]

  defp per_subject(%Product{grant_config: config}) do
    config = config || %{}
    config["per_subject"] || config[:per_subject]
  end

  @doc "The subject a purchase's or a checkout's `metadata` names, or nil."
  @spec subject(map() | nil) :: String.t() | nil
  def subject(%{"subject" => subject}) when is_binary(subject) and subject != "", do: subject
  def subject(_metadata), do: nil

  @doc """
  The entitlement key a purchase of `product` for `subject` grants: the
  product's own, or `"<key>:<subject>"` for a per-subject product.
  """
  @spec entitlement_key(Product.t(), String.t() | nil) :: String.t()
  def entitlement_key(%Product{} = product, subject) do
    if per_subject?(product) and is_binary(subject),
      do: product_entitlement_key(product) <> ":" <> subject,
      else: product_entitlement_key(product)
  end

  @doc "The entitlement key a purchase grants (`entitlement_key/2`)."
  @spec purchase_entitlement_key(Purchase.t()) :: String.t()
  def purchase_entitlement_key(%Purchase{product: %Product{} = product, metadata: metadata}),
    do: entitlement_key(product, subject(metadata))

  # ---------------------------------------------------------------------------
  # Admin
  # ---------------------------------------------------------------------------

  @doc delegate_to: {Admin, :admin_stats, 0}
  defdelegate admin_stats(), to: Admin

  @doc delegate_to: {Charges, :revenue_summary, 1}
  defdelegate revenue_summary(opts \\ []), to: Charges

  @doc delegate_to: {Admin, :stripe_config_status, 0}
  defdelegate stripe_config_status(), to: Admin

  @doc delegate_to: {Admin, :provider_adapter_statuses, 0}
  defdelegate provider_adapter_statuses(), to: Admin

  @doc delegate_to: {Admin, :list_admin_products, 1}
  defdelegate list_admin_products(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_products, 1}
  defdelegate count_products(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :list_admin_provider_products, 1}
  defdelegate list_admin_provider_products(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_provider_products, 1}
  defdelegate count_provider_products(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :list_admin_purchases, 1}
  defdelegate list_admin_purchases(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_purchases, 1}
  defdelegate count_purchases(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :list_admin_entitlements, 1}
  defdelegate list_admin_entitlements(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_entitlements, 1}
  defdelegate count_entitlements(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :list_provider_events, 1}
  defdelegate list_provider_events(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_provider_events, 1}
  defdelegate count_provider_events(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :list_reconciliation_cursors, 1}
  defdelegate list_reconciliation_cursors(opts \\ []), to: Admin

  @doc delegate_to: {Admin, :count_reconciliation_cursors, 1}
  defdelegate count_reconciliation_cursors(opts \\ []), to: Admin

  @spec record_provider_event(String.t(), String.t(), String.t(), map(), map()) ::
          {:ok, ProviderEvent.t(), boolean()} | {:error, Ecto.Changeset.t()}
  def record_provider_event(provider, event_id, event_type, payload, metadata \\ %{})
      when is_binary(provider) and is_binary(event_id) and is_binary(event_type) and
             is_map(payload) and is_map(metadata) do
    case Repo.get_by(ProviderEvent, provider: provider, event_id: event_id) do
      %ProviderEvent{} = event ->
        {:ok, event, false}

      nil ->
        %ProviderEvent{}
        |> ProviderEvent.changeset(%{
          provider: provider,
          event_id: event_id,
          event_type: event_type,
          payload: payload,
          metadata: metadata,
          # Deliberately nil. Stamped at insert, *before* the handler runs, a
          # handler that failed (a database blip, an upstream timeout while
          # fetching the subscription) would return an error to the provider,
          # and the provider's retry would match this row and be dismissed as
          # a duplicate. The event would be lost for good (a customer who paid
          # and is never fulfilled, a refund that never withdraws the
          # entitlement) with no path to recovery.
          processed_at: nil
        })
        |> Repo.insert()
        |> case do
          {:ok, event} -> {:ok, event, true}
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  @doc """
  Stamp a provider event as fully handled. Only then does a retry of the same
  event id count as a duplicate.
  """
  @spec mark_event_processed(ProviderEvent.t()) ::
          {:ok, ProviderEvent.t()} | {:error, Ecto.Changeset.t()}
  def mark_event_processed(%ProviderEvent{} = event) do
    event
    |> ProviderEvent.changeset(%{processed_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end

  # Decide whether a webhook delivery should run, and stamp it when it does.
  #
  # `record_provider_event/5` answers "have I seen this event id before?".
  # That is not the same question as "has it been handled?": a row written
  # with `processed_at` already set, *before* the handler runs, means a handler
  # that failed returns an error to the provider and the provider's retry is
  # dismissed as a duplicate. A paid checkout could go permanently unfulfilled,
  # a refund permanently un-revoked, with nothing to recover from.
  #
  # So the row is written unprocessed, and only a *completed* delivery counts
  # as a duplicate. A retry of an event we recorded but never finished runs
  # again — webhook handlers are idempotent (`fulfill_purchase/2` locks the row
  # and returns `:already_fulfilled`), so re-running one is safe and losing one
  # is not.
  #
  # Deliveries of one event take turns, so a retry that lands while the first
  # is still running waits and then finds it processed. Re-running a finished
  # event is safe; running one twice at once only stays safe while every
  # handler is, which each gate (`fulfill_purchase/2`, `revoke_purchase/2`)
  # keeps on its own as well. `Lock.Local`, not a database lock: a handler
  # calls the provider over HTTP and fires hooks, and only this event's other
  # deliveries wait for it.
  @doc false
  def claim_provider_event(provider, event_id, event_type, event, fun) do
    Lock.Local.trans({__MODULE__, :provider_event, provider, event_id}, fn ->
      case record_provider_event(provider, event_id, event_type, event) do
        {:ok, %ProviderEvent{processed_at: %DateTime{}}, false} ->
          {:ok, :duplicate}

        {:ok, %ProviderEvent{} = record, _new_or_unprocessed} ->
          case fun.() do
            {:error, _reason} = error ->
              error

            result ->
              _ = mark_event_processed(record)
              result
          end

        {:error, reason} ->
          {:error, reason}
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Internals
  # ---------------------------------------------------------------------------

  defp maybe_active_only(query, true), do: query
  defp maybe_active_only(query, false), do: from(p in query, where: p.active == true)

  defp preload_product(nil), do: nil
  defp preload_product(provider_product), do: Repo.preload(provider_product, :product)

  @doc false
  def preload_purchase(nil), do: nil
  def preload_purchase(purchase), do: Repo.preload(purchase, [:product, :provider_product])

  @doc false
  def resolve_provider_product(provider, %{"provider_product_id" => id}) do
    case Gamend.UUIDv7.cast_or_nil(id) do
      nil ->
        {:error, :invalid_provider_product_id}

      provider_product_id ->
        case get_provider_product(provider_product_id) do
          %ProviderProduct{provider: ^provider, active: true, product: %Product{active: true}} =
              provider_product ->
            {:ok, provider_product}

          _ ->
            {:error, :provider_product_not_found}
        end
    end
  end

  # A SKU may have several active rows for one provider (a host pricing by
  # country keeps one Stripe price per band). Picking one with `limit: 1` and
  # no order sold whichever the database returned first, a cheaper band
  # included, so a SKU that names more than one row has to be bought by
  # `provider_product_id`, which the host's own page chooses.
  def resolve_provider_product(provider, %{"product_sku" => sku}) when is_binary(sku) do
    query =
      from pp in ProviderProduct,
        join: p in assoc(pp, :product),
        where:
          pp.provider == ^provider and pp.active == true and p.active == true and p.sku == ^sku,
        preload: [product: p],
        limit: 2

    case Repo.all(query) do
      [%ProviderProduct{} = provider_product] -> {:ok, provider_product}
      [] -> {:error, :provider_product_not_found}
      [_first, _second] -> {:error, :ambiguous_product_sku}
    end
  end

  def resolve_provider_product(_provider, _attrs), do: {:error, :missing_product_reference}

  @doc false
  def ensure_checkout_allowed(
        %User{} = user,
        %ProviderProduct{product: %Product{} = product},
        attrs
      ) do
    with :ok <- ensure_subject(product, attrs),
         :ok <- ensure_single_ownership_quantity(product, attrs),
         :ok <- ensure_single_ownership_available(user, product, subject(attrs["metadata"])) do
      ensure_game_allows_purchase(user, product)
    end
  end

  def ensure_checkout_allowed(_user, _provider_product, _attrs), do: :ok

  # The game's veto, and the last one before money moves: a plugin can refuse to
  # sell to this player — an unlinked account whose entitlement would be
  # stranded on one device, a region it does not ship to, a player it has
  # banned. Runs on every provider path, because a gate only one of them
  # respects is not a gate.
  defp ensure_game_allows_purchase(%User{} = user, %Product{} = product) do
    case Gamend.Hooks.internal_call(:before_purchase, [user, product]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # A per-subject product bought for no subject would grant the bare key,
  # which no host reads.
  defp ensure_subject(%Product{} = product, attrs) do
    if per_subject?(product) and subject(attrs["metadata"]) == nil,
      do: {:error, :subject_required},
      else: :ok
  end

  defp ensure_single_ownership_quantity(%Product{kind: kind}, attrs)
       when kind in [ProductKind.entitlement(), ProductKind.subscription()] do
    if Params.parse_positive_int(attrs["quantity"], 1) == 1 do
      :ok
    else
      {:error, :quantity_not_allowed}
    end
  end

  defp ensure_single_ownership_quantity(_product, _attrs), do: :ok

  defp ensure_single_ownership_available(%User{} = user, %Product{kind: kind} = product, subject)
       when kind in [ProductKind.entitlement(), ProductKind.subscription()] do
    key = entitlement_key(product, subject)

    cond do
      # Held already, unless it is a longer plan than the subscription the
      # user holds it by (`Upgrades`): that one replaces it.
      has_entitlement?(user.id, key) and not Upgrades.upgrade?(user.id, product) ->
        {:error, :already_owned}

      purchase_in_progress?(user.id, key) ->
        {:error, :purchase_already_in_progress}

      true ->
        :ok
    end
  end

  defp ensure_single_ownership_available(_user, _product, _subject), do: :ok

  defp purchase_in_progress?(user_id, entitlement_key),
    do: purchases_in_progress(user_id, entitlement_key) != []

  @doc false
  def purchases_in_progress(user_id, entitlement_key) do
    from(p in Purchase,
      where: p.user_id == ^user_id and p.status == ^PurchaseStatus.requires_action(),
      preload: [:product]
    )
    |> Repo.all()
    |> Enum.filter(fn %Purchase{} = purchase ->
      purchase_entitlement_key(purchase) == entitlement_key
    end)
  end

  @doc false
  def mark_purchase_failed(%Purchase{} = purchase, reason, provider_reason) do
    payload = %{
      "failure_reason" => reason,
      "provider_reason" => inspect(provider_reason) |> String.slice(0, 1_000)
    }

    result =
      purchase
      |> Purchase.changeset(%{
        status: PurchaseStatus.failed(),
        raw_provider_payload: Params.merge_payload(purchase.raw_provider_payload, payload)
      })
      |> Repo.update()
      |> tap_bump({:payments, :purchase_version})

    # In the message, not only as metadata: the admin Logs page and the file
    # handler print the message, and the reason is the part worth reading.
    Logger.warning(
      "Payment checkout failed provider=#{purchase.provider} reason=#{reason} " <>
        "purchase_id=#{purchase.id} order_id=#{purchase.order_id} " <>
        "provider_reason=#{inspect(provider_reason) |> String.slice(0, 500)}"
    )

    Counters.count("checkout.failed",
      provider: purchase.provider,
      reason: provider_error_code(provider_reason)
    )

    result
  end

  @doc """
  A short code for a failure, for a counter's dimension: Stripe's own error
  code when it sent one (`card_declined`, `resource_missing`), the atom for
  ours, never the message.
  """
  @spec provider_error_code(term()) :: String.t()
  def provider_error_code({:stripe_error, %{} = error}) do
    code = get_in(error, ["extra", "raw_error", "code"]) || error["code"]
    if is_binary(code) or is_atom(code), do: to_string(code), else: "stripe_error"
  end

  def provider_error_code({reason, _detail}) when is_atom(reason), do: Atom.to_string(reason)
  def provider_error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  def provider_error_code(%Ecto.Changeset{}), do: @invalid
  def provider_error_code(_reason), do: @error

  @doc false
  def mark_purchase_requires_action(%Purchase{} = purchase, session) when is_map(session) do
    metadata =
      purchase.metadata
      |> Map.put("stripe_checkout_url", session["url"])
      |> Map.put("stripe_session_id", session["id"])

    purchase
    |> Purchase.changeset(%{
      status: PurchaseStatus.requires_action(),
      provider_transaction_id: session["id"],
      metadata: metadata,
      raw_provider_payload:
        Params.merge_payload(purchase.raw_provider_payload, %{"stripe_session" => session})
    })
    |> Repo.update()
    |> tap_bump({:payments, :purchase_version})
  end

  defp mark_steam_purchase_requires_action(%Purchase{} = purchase, result) when is_map(result) do
    params = steam_response_params(result)

    metadata =
      purchase.metadata
      |> Map.put("steam_url", params["steamurl"])
      |> Map.put("steam_transaction_id", params["transid"])
      |> Params.put_if_present(
        "steam_agreements",
        params["agreements"],
        not is_nil(params["agreements"])
      )

    purchase
    |> Purchase.changeset(%{
      status: PurchaseStatus.requires_action(),
      provider_transaction_id: params["transid"] || purchase.provider_transaction_id,
      metadata: metadata,
      raw_provider_payload:
        Params.merge_payload(purchase.raw_provider_payload, %{"steam_init" => result})
    })
    |> Repo.update()
    |> tap_bump({:payments, :purchase_version})
  end

  @doc false
  def update_purchase_from_validation(%Purchase{} = purchase, validation) do
    validated_status = validated_status(validation, purchase.user_id)

    attrs = %{
      # A completed purchase is never moved back to pending.
      #
      # `status_before_fulfillment/1` maps "completed" to "pending" so that a
      # *new* purchase can go through `fulfill_purchase/2` once. Applied to an
      # already-completed row it re-armed fulfilment, so an Apple activation
      # notification arriving after the client had already validated the same
      # transaction fulfilled it a second time — firing
      # `after_purchase_fulfilled` twice, which for the bundled example hook
      # means granting the currency twice. Renewals extend the entitlement via
      # `expires_at` below; they do not need a second fulfilment.
      status: next_validated_status(purchase, validated_status),
      provider_transaction_id: validation["transaction_id"] || purchase.provider_transaction_id,
      provider_original_transaction_id:
        validation["original_transaction_id"] || purchase.provider_original_transaction_id,
      quantity: validation["quantity"] || purchase.quantity,
      currency: validation["currency"] || purchase.currency,
      amount: validation["amount"] || purchase.amount,
      environment: validation["environment"] || purchase.environment,
      expires_at: Params.parse_datetime(validation["expires_at"]) || purchase.expires_at,
      raw_provider_payload:
        Params.merge_payload(
          purchase.raw_provider_payload,
          validation["raw_payload"] || validation
        )
    }

    purchase
    |> Purchase.changeset(attrs)
    |> Repo.update()
    |> tap_bump({:payments, :purchase_version})
  end

  defp apply_validated_status(%Purchase{} = purchase, %{"status" => status})
       when status in [PurchaseStatus.refunded(), PurchaseStatus.revoked()] do
    revoke_purchase(purchase, %{
      "status" => status,
      "reason" => "provider_validation",
      "payload" => purchase.raw_provider_payload || %{}
    })
  end

  defp apply_validated_status(%Purchase{} = purchase, %{"status" => PurchaseStatus.completed()}) do
    fulfill_purchase(purchase, purchase.raw_provider_payload || %{})
  end

  defp apply_validated_status(%Purchase{} = purchase, _validation), do: {:ok, purchase}

  defp complete_purchase(%Purchase{} = purchase, provider_payload) do
    purchase
    |> Purchase.changeset(%{
      status: PurchaseStatus.completed(),
      purchased_at: purchase.purchased_at || DateTime.utc_now(:second),
      raw_provider_payload: Params.merge_payload(purchase.raw_provider_payload, provider_payload)
    })
    |> Repo.update()
    |> tap_bump({:payments, :purchase_version})
  end

  @doc """
  A store renewed a subscription already sold (Apple's `DID_RENEW`, a Play
  renewal): the purchase's `expires_at` moved on, and the entitlement it
  granted follows it. `fulfill_purchase/2` grants once, so without this the
  entitlement ended with the first period while the store kept charging.
  Leaves alone a row that already runs as long or longer (a lifetime bought
  since, another store's longer period) and a purchase not completed.
  """
  @spec renew_purchase_entitlement(Purchase.t()) :: :ok | {:error, term()}
  def renew_purchase_entitlement(
        %Purchase{status: PurchaseStatus.completed(), expires_at: %DateTime{} = until} = purchase
      ) do
    purchase = Repo.preload(purchase, :product)

    case Repo.get_by(Entitlement,
           user_id: purchase.user_id,
           key: purchase_entitlement_key(purchase)
         ) do
      %Entitlement{} = entitlement ->
        if runs_to?(entitlement, until), do: :ok, else: grant_purchase(purchase)

      nil ->
        grant_purchase(purchase)
    end
  end

  def renew_purchase_entitlement(%Purchase{}), do: :ok

  defp runs_to?(%Entitlement{status: EntitlementStatus.active(), expires_at: nil}, _until),
    do: true

  defp runs_to?(
         %Entitlement{status: EntitlementStatus.active(), expires_at: %DateTime{} = at},
         until
       ),
       do: DateTime.compare(at, until) != :lt

  defp runs_to?(_entitlement, _until), do: false

  defp grant_purchase(%Purchase{product: %Product{kind: ProductKind.consumable()}}), do: :ok

  defp grant_purchase(%Purchase{product: %Product{} = product} = purchase) do
    key = purchase_entitlement_key(purchase)
    expires_at = purchase.expires_at || entitlement_expiry(product)
    now = DateTime.utc_now(:second)

    # The fulfilment locks its purchase, not this row. Two purchases of one
    # key fulfilled at once (a renewal's and the original's, two stores) both
    # read no row and both inserted; the second failed the unique index and
    # rolled its fulfilment back, leaving a paid purchase pending. Under the
    # row's lock the second reads the first's row and takes it over.
    with_entitlement_lock(purchase.user_id, key, fn ->
      entitlement =
        Repo.get_by(Entitlement, user_id: purchase.user_id, key: key) || %Entitlement{}

      attrs = %{
        user_id: purchase.user_id,
        product_id: product.id,
        source_purchase_id: purchase.id,
        key: key,
        status: EntitlementStatus.active(),
        starts_at: now,
        expires_at: expires_at,
        revoked_at: nil,
        metadata:
          entitlement.metadata
          |> carried_metadata()
          |> Map.merge(%{"product_sku" => product.sku, "provider" => purchase.provider})
      }

      case entitlement |> Entitlement.changeset(attrs) |> Repo.insert_or_update() do
        {:ok, entitlement} -> entitlement
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, entitlement} ->
        after_entitlement_changed(entitlement)
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  # What a row keeps when a new purchase takes it over: a note a grant or the
  # host left, never the previous purchase's subscription or its revocation.
  # A stale `stripe_subscription_status` of "past_due" from an old plan would
  # otherwise read as the new purchase's.
  defp carried_metadata(metadata) when is_map(metadata) do
    Map.reject(metadata, fn {key, _value} ->
      String.starts_with?(key, "stripe_") or
        key in ["revocation_reason", "product_sku", @provider, PurchaseMetadata.paid_through()]
    end)
  end

  defp carried_metadata(_metadata), do: %{}

  defp create_validated_store_purchase(
         %User{} = user,
         %ProviderProduct{provider: provider} = provider_product,
         transaction_id,
         validation
       ) do
    validated_status = validated_status(validation, user.id)

    attrs = %{
      "status" => status_before_fulfillment(validated_status),
      "provider_transaction_id" => validation["transaction_id"],
      "provider_original_transaction_id" => validation["original_transaction_id"],
      "quantity" => validation["quantity"] || 1,
      "currency" => validation["currency"],
      "amount" => validation["amount"],
      "environment" => validation["environment"] || ProviderConfig.environment(),
      "expires_at" => Params.parse_datetime(validation["expires_at"]),
      "metadata" => Map.take(validation["metadata"] || %{}, ["subject"]),
      "raw_provider_payload" => validation["raw_payload"] || validation
    }

    # The claim and the insert under one lock, keyed on the receipt's
    # subscription. Checked before and inserted after with nothing between
    # them, user A validating one renewal while user B validated another of
    # the same subscription both found it unclaimed, and both were fulfilled:
    # one subscription, an entitlement on two accounts. The same receipt sent
    # twice at once (a retry) now finds the first's purchase here and answers
    # it as seen. Fulfilment runs after, outside the lock: it fires hooks.
    "store_receipt"
    |> Lock.serialize(receipt_lock_key(provider, transaction_id, validation), fn ->
      case receipt_claim(user, provider, transaction_id, validation) do
        :unclaimed ->
          case create_purchase(user, provider_product, attrs) do
            {:ok, purchase} -> {:created, purchase}
            {:error, changeset} -> Repo.rollback(changeset)
          end

        {:seen, purchase} ->
          {:seen, purchase}

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {:created, purchase}} ->
        with {:ok, fulfilled} <- maybe_fulfill_validated_purchase(purchase, validated_status) do
          {:ok, %{purchase: fulfilled, seen_before: false}}
        end

      {:ok, {:seen, purchase}} ->
        seen_receipt(purchase, validation)

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A receipt this user validated before. A purchase still pending although
  # the receipt now says it is paid is fulfilled here: its fulfilment failed
  # after the insert (or the store reported it pending then), and answering it
  # as seen and nothing more left no way for a revalidation to finish it. So is
  # a test purchase refused before its account was named in
  # `GAMEND_PAYMENTS_SANDBOX_ACCOUNTS`. `fulfill_purchase/2` locks the row, so a
  # webhook fulfilling it at the same time does not fulfil it twice.
  defp seen_receipt(%Purchase{status: status} = purchase, validation)
       when status in [PurchaseStatus.pending(), PurchaseStatus.failed()] do
    if validated_status(validation, purchase.user_id) == PurchaseStatus.completed() do
      with {:ok, fulfilled} <- fulfill_purchase(purchase, purchase.raw_provider_payload || %{}) do
        {:ok, %{purchase: fulfilled, seen_before: true}}
      end
    else
      {:ok, %{purchase: purchase, seen_before: true}}
    end
  end

  defp seen_receipt(%Purchase{} = purchase, _validation),
    do: {:ok, %{purchase: purchase, seen_before: true}}

  # What the receipt says the purchase is, as far as fulfilment goes.
  defp validated_status(validation, user_id) do
    if refused_test_purchase?(validation["environment"], user_id) do
      # Recorded, never fulfilled.
      #
      # A sandbox or TestFlight transaction is signed by Apple exactly like a
      # real one, and a Google test purchase verifies exactly like a real one,
      # so every other check passes. The environment was decoded and stored
      # but never compared against the server's own — which meant anyone with
      # a TestFlight build or a sandbox tester account got every in-app
      # purchase for free on the production server.
      PurchaseStatus.failed()
    else
      validation["status"] || PurchaseStatus.completed()
    end
  end

  # A transaction from an environment this server does not serve, bought by
  # an account not named in `GAMEND_PAYMENTS_SANDBOX_ACCOUNTS`.
  #
  # Apple reports `Sandbox` for both the sandbox and TestFlight; Google reports
  # `purchaseType` 0 for a test purchase and 1 for a promo. None of them
  # represent money, so on a production server they must not produce goods.
  # A non-production deployment accepts them, which is the whole point of one.
  # Both adapters already normalise their provider's own field into
  # `"environment"` — Apple maps `Sandbox`/`Xcode`, Google maps `purchaseType`
  # 0 — so one comparison covers all of them.
  #
  # The named accounts are the exception: App Review buys in the sandbox
  # against the production server, and a purchase that unlocks nothing is a
  # rejection. Asked at validation and again at fulfilment, because a store's
  # renewal notification fulfils a purchase without validating it.
  defp refused_test_purchase?(environment, user_id) do
    ProviderConfig.production?() and is_binary(environment) and
      String.downcase(environment) != PaymentEnvironment.production() and
      not sandbox_account?(user_id)
  end

  defp sandbox_account?(user_id) when is_binary(user_id) do
    case ProviderConfig.sandbox_accounts() do
      [] ->
        false

      emails ->
        case Repo.get(User, user_id) do
          %User{email: email} when is_binary(email) -> String.downcase(email) in emails
          _ -> false
        end
    end
  end

  defp sandbox_account?(_user_id), do: false

  # Terminal states a re-validation must not walk back out of.
  defp next_validated_status(
         %Purchase{status: PurchaseStatus.completed()},
         PurchaseStatus.completed()
       ),
       do: PurchaseStatus.completed()

  defp next_validated_status(_purchase, status), do: status_before_fulfillment(status)

  defp status_before_fulfillment(PurchaseStatus.completed()), do: PurchaseStatus.pending()
  defp status_before_fulfillment(status), do: status

  defp maybe_fulfill_validated_purchase(%Purchase{} = purchase, PurchaseStatus.completed()) do
    fulfill_purchase(purchase, purchase.raw_provider_payload)
  end

  defp maybe_fulfill_validated_purchase(%Purchase{} = purchase, _status), do: {:ok, purchase}

  @doc false
  def processed_result({:ok, _purchase}), do: {:ok, :processed}
  def processed_result({:error, reason}), do: {:error, reason}

  @doc false
  # A deleted account's purchase stays as the record of the sale, with nobody
  # left to act for. Found, every event about it fails on its missing owner
  # (`Purchase.changeset/2`), which Stripe retries for three days and can then
  # disable the endpoint over.
  def purchase_from_provider_object(object) do
    case provider_object_purchase(object) do
      {:ok, %Purchase{user_id: nil}} -> {:error, :purchase_not_found}
      found -> found
    end
  end

  defp provider_object_purchase(object) do
    metadata = object["metadata"] || %{}

    cond do
      is_binary(metadata["purchase_id"]) ->
        purchase_by_id_result(metadata["purchase_id"])

      is_binary(metadata["order_id"]) ->
        case get_purchase_by_order_id(metadata["order_id"]) do
          %Purchase{} = purchase -> {:ok, purchase}
          nil -> {:error, :purchase_not_found}
        end

      is_binary(object["charge"]) ->
        purchase_from_original_transaction(object["charge"])

      is_binary(object["charge_id"]) ->
        purchase_from_original_transaction(object["charge_id"])

      is_binary(object["id"]) ->
        case get_purchase_by_provider_transaction(ProviderId.stripe(), object["id"]) do
          %Purchase{} = purchase ->
            {:ok, purchase}

          nil ->
            object["id"]
            |> purchase_from_original_transaction()
        end

      true ->
        {:error, :purchase_not_found}
    end
  end

  defp purchase_by_id_result(id) do
    case get_purchase(id) do
      %Purchase{} = purchase -> {:ok, purchase}
      nil -> {:error, :purchase_not_found}
    end
  end

  @doc false
  def get_user_subscription_entitlement(%User{} = user, entitlement_id) do
    Entitlement
    |> Repo.get(entitlement_id)
    |> Repo.preload([:product, source_purchase: [:product, :provider_product]])
    |> case do
      %Entitlement{
        user_id: user_id,
        product: %Product{kind: ProductKind.subscription()},
        source_purchase: %Purchase{provider: ProviderId.stripe()}
      } = entitlement
      when user_id == user.id ->
        {:ok, entitlement}

      %Entitlement{user_id: user_id, product: %Product{kind: ProductKind.subscription()}}
      when user_id == user.id ->
        {:error, :not_stripe_subscription}

      %Entitlement{user_id: user_id} when user_id == user.id ->
        {:error, :not_subscription_entitlement}

      _ ->
        {:error, :entitlement_not_found}
    end
  end

  # A dispute always takes effect. A refund object counts only when its status
  # says the money actually moved; a `charge.refunded` counts only when the
  # charge was refunded in full, since a partial refund is not a revocation.
  @doc false
  def reversal_effective?("charge.dispute" <> _rest, _object), do: true

  def reversal_effective?(StripeEvent.charge_refunded(), object) do
    case {object["amount"], object["amount_refunded"]} do
      {amount, refunded} when is_integer(amount) and is_integer(refunded) -> refunded >= amount
      _unknown -> true
    end
  end

  # A refund object counts only when it is one of ours (`StripeRefunds` puts
  # the purchase id on it, and refunds in full): a refund made in the
  # Dashboard may be partial, and its object does not say what share of the
  # charge it was. A full one also sends `charge.refunded`, which does.
  def reversal_effective?(_refund_event, object) do
    ours? = is_binary(get_in(object, ["metadata", "purchase_id"]))

    ours? and
      case object["status"] do
        status when is_binary(status) -> status == StripeStatus.succeeded()
        _unknown -> true
      end
  end

  defp purchase_from_original_transaction(nil), do: {:error, :purchase_not_found}

  defp purchase_from_original_transaction(transaction_id) when is_binary(transaction_id) do
    case get_purchase_by_provider_original_transaction(ProviderId.stripe(), transaction_id) do
      %Purchase{} = purchase -> {:ok, purchase}
      nil -> {:error, :purchase_not_found}
    end
  end

  @doc false
  def find_provider_purchase(provider, transaction_id, original_transaction_id) do
    [
      fn ->
        if is_binary(transaction_id) and transaction_id != "" do
          get_purchase_by_provider_transaction(provider, transaction_id)
        end
      end,
      fn ->
        if is_binary(original_transaction_id) and original_transaction_id != "" do
          get_purchase_by_provider_original_transaction(provider, original_transaction_id)
        end
      end
    ]
    |> Enum.reduce_while(nil, fn finder, _acc ->
      case finder.() do
        %Purchase{} = purchase -> {:halt, purchase}
        _ -> {:cont, nil}
      end
    end)
  end

  @doc false
  def provider_event_hash(provider, raw_body) do
    digest = :crypto.hash(:sha256, raw_body) |> Base.encode16(case: :lower)
    "#{provider}_#{digest}"
  end

  defp steam_response_params(%{"response" => %{"params" => params}}) when is_map(params),
    do: params

  defp steam_response_params(%{"response" => params}) when is_map(params), do: params
  defp steam_response_params(params) when is_map(params), do: params

  # One row at a time, to keep each row's metadata: it was overwritten with
  # the reason alone, losing the subscription's id and whatever a grant had
  # recorded on the same row. A purchase has one or two rows.
  #
  # Each under its row's lock (`change_entitlement/2`), on the row as it is
  # then: a grant landing beside the revocation kept its metadata only by luck.
  defp revoke_entitlements_for_purchase(%Purchase{} = purchase, now, reason) do
    purchase
    |> change_purchase_rows(fn entitlement ->
      %{
        status: EntitlementStatus.revoked(),
        revoked_at: entitlement.revoked_at || now,
        metadata: Map.put(entitlement.metadata || %{}, "revocation_reason", reason)
      }
    end)
  end

  # The rows `purchase` made, each changed by `fun` under its lock. A row that
  # left the purchase meanwhile (another purchase took it over) is left alone.
  defp change_purchase_rows(%Purchase{id: purchase_id}, fun) do
    # In key order, as `with_entitlement_locks/3` takes several of one user's.
    from(e in Entitlement, where: e.source_purchase_id == ^purchase_id)
    |> Repo.all()
    |> Enum.sort_by(&{&1.user_id, &1.key})
    |> Enum.flat_map(fn entitlement ->
      {:ok, {_before, changed}} =
        change_entitlement(entitlement, fn
          %Entitlement{source_purchase_id: ^purchase_id} = row -> fun.(row)
          _taken_over -> :unchanged
        end)

      case changed do
        %Entitlement{source_purchase_id: ^purchase_id} -> [changed]
        _gone_or_taken -> []
      end
    end)
  end

  defp after_purchase_fulfilled(%Purchase{} = purchase) do
    Gamend.Broadcast.publish("user:#{purchase.user_id}", {:purchase_updated, purchase})
    log_purchase(@fulfilled, purchase)
    Counters.count("purchase.fulfilled", purchase_dims(purchase))

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_purchase_fulfilled, [purchase])
    end)

    # A purchase that took an entitlement over from a Stripe subscription
    # ends that subscription (`Upgrades.supersede/1`). After the commit, and
    # never in the fulfilment's way: a Stripe error is logged, counted and
    # left for `StripeSweeper`.
    Gamend.Async.run(fn -> Upgrades.supersede(purchase) end)
  end

  defp after_purchase_revoked(%Purchase{} = purchase) do
    Gamend.Broadcast.publish("user:#{purchase.user_id}", {:purchase_updated, purchase})
    log_purchase(PurchaseStatus.revoked(), purchase)

    Counters.count(
      "purchase.revoked",
      [{:reason, purchase.status} | purchase_dims(purchase)]
    )

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_purchase_revoked, [purchase])
    end)
  end

  # One line per change of hands, at info so production keeps it: a payment
  # left no trace in the logs at all before.
  defp log_purchase(what, %Purchase{} = purchase) do
    Logger.info(
      "Payment #{what} provider=#{purchase.provider} sku=#{purchase_sku(purchase)} " <>
        "status=#{purchase.status} purchase_id=#{purchase.id} order_id=#{purchase.order_id} " <>
        "user_id=#{purchase.user_id} reason=#{(purchase.metadata || %{})["revocation_reason"]}"
    )
  end

  @doc false
  def purchase_dims(%Purchase{} = purchase),
    do: [provider: purchase.provider, sku: purchase_sku(purchase)]

  defp purchase_sku(%Purchase{product: %Product{sku: sku}}), do: sku
  defp purchase_sku(%Purchase{}), do: nil

  @doc false
  def after_entitlement_changed(%Entitlement{} = entitlement) do
    # The one eviction point for `entitlement_rows/1`: every entitlement write
    # ends here. Inside a transaction `invalidate/1` evicts again on commit.
    _ = Gamend.Cache.invalidate(entitlements_key(entitlement.user_id))

    Gamend.Broadcast.publish(
      "user:#{entitlement.user_id}",
      {:entitlement_changed, entitlement}
    )

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_entitlement_changed, [entitlement])
    end)
  end

  @doc false
  def provider_adapter(provider) do
    adapters =
      Application.get_env(:gamend_core, :payment_provider_adapters, [])

    # A `case` with no catch-all raised CaseClauseError on any other string,
    # which is a 500 for what is really "no such provider".
    case provider do
      ProviderId.apple() -> Keyword.get(adapters, :apple, Providers.Apple)
      ProviderId.google() -> Keyword.get(adapters, :google, Providers.Google)
      ProviderId.steam() -> Keyword.get(adapters, :steam, Providers.Steam)
      _other -> nil
    end
  end

  @doc false
  def stripe_adapter do
    Application.get_env(
      :gamend_core,
      :stripe_adapter,
      Gamend.Payments.Providers.Stripe
    )
  end

  defp entitlement_expiry(%Product{kind: ProductKind.subscription(), grant_config: config}) do
    duration = Params.parse_positive_int((config || %{})["duration_seconds"], 0)

    if duration > 0 do
      DateTime.utc_now(:second) |> DateTime.add(duration, :second)
    end
  end

  defp entitlement_expiry(_product), do: nil

  defp total_amount(nil, _quantity), do: nil

  defp total_amount(unit_amount, quantity) when is_integer(unit_amount),
    do: unit_amount * quantity

  defp generate_order_id do
    "ord_" <> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
  end

  defp generate_steam_order_id do
    int = :crypto.strong_rand_bytes(8) |> :binary.decode_unsigned()

    int |> rem(9_000_000_000_000_000_000) |> Kernel.+(1_000_000_000_000_000_000) |> to_string()
  end

  @doc false
  def source_label({label, _value}), do: label
  def source_label(nil), do: nil
end
