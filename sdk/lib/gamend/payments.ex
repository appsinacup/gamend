defmodule Gamend.Payments do
  @moduledoc ~S"""
  Payment catalog, purchase ledger, and entitlements.

  Provider-specific integrations validate or create transactions, but this
  context remains the source of truth for what a user owns inside the game.


  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @doc ~S"""
    Refund any Stripe purchase not refunded yet, with no window: the admin page's.
  """
  @spec admin_refund_stripe_purchase(Ecto.UUID.t()) ::
          {:ok, %{purchase: Gamend.Payments.Purchase.t(), refund: map()}} | {:error, term()}
  def admin_refund_stripe_purchase(_purchase_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.admin_refund_stripe_purchase/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec admin_stats() :: map()
  def admin_stats() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Payments.admin_stats/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether an admin can refund `purchase`: any Stripe purchase not refunded yet, at any time.
  """
  @spec admin_stripe_refundable?(Gamend.Payments.Purchase.t()) :: boolean()
  def admin_stripe_refundable?(_purchase) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.admin_stripe_refundable?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec cancel_stripe_subscription_at_period_end(Gamend.Accounts.User.t(), Ecto.UUID.t()) ::
          {:ok,
           %{
             purchase: Gamend.Payments.Purchase.t(),
             entitlement: Gamend.Payments.Entitlement.t(),
             stripe_subscription: map()
           }}
          | {:error, term()}
  def cancel_stripe_subscription_at_period_end(_user, _entitlement_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.cancel_stripe_subscription_at_period_end/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Move the user's subscription behind `entitlement_id` to `target`, an active
    Stripe price of another subscription product with the same period, the
    same currency and the same `per_subject`. Options: `end_trial: true`.
    
    Refuses with core's `get_user_subscription_entitlement/2` errors,
    `:not_for_sale` (an inactive or non-Stripe price), `:same_product`,
    `:incompatible_product`, `:already_owned`, `:subscription_not_active`
    (only `active` and `trialing` change) and `:several_items`; Stripe's
    refusal, a card declined among them, as `{:stripe_error, error}`.
    
  """
  @spec change_stripe_subscription(
          Gamend.Accounts.User.t(),
          Ecto.UUID.t(),
          Gamend.Payments.ProviderProduct.t(),
          keyword()
        ) ::
          {:ok,
           %{
             purchase: Gamend.Payments.Purchase.t(),
             entitlement: Gamend.Payments.Entitlement.t(),
             stripe_subscription: map()
           }}
          | {:error, term()}
  def change_stripe_subscription(_user, _entitlement_id, _target, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.change_stripe_subscription/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts `list_catalog/2`'s entries.
  """
  @spec count_catalog(String.t() | [String.t()] | nil) :: non_neg_integer()
  def count_catalog(_provider \\ nil) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_catalog/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_entitlements(keyword()) :: non_neg_integer()
  def count_entitlements(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_entitlements/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_products(keyword()) :: non_neg_integer()
  def count_products(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_products/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_provider_events(keyword()) :: non_neg_integer()
  def count_provider_events(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_provider_events/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_provider_products(keyword()) :: non_neg_integer()
  def count_provider_products(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_provider_products/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_purchases(keyword()) :: non_neg_integer()
  def count_purchases(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_purchases/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_reconciliation_cursors(keyword()) :: non_neg_integer()
  def count_reconciliation_cursors(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_reconciliation_cursors/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts `list_user_entitlements/2`'s entitlements; takes `:include_inactive`.
  """
  @spec count_user_entitlements(
          Ecto.UUID.t(),
          keyword()
        ) :: non_neg_integer()
  def count_user_entitlements(_user_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_user_entitlements/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts `list_user_purchases/2`'s purchases; takes `:unpaid`.
  """
  @spec count_user_purchases(
          Ecto.UUID.t(),
          keyword()
        ) :: non_neg_integer()
  def count_user_purchases(_user_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.count_user_purchases/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec create_product(map()) :: {:ok, Gamend.Payments.Product.t()} | {:error, Ecto.Changeset.t()}
  def create_product(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.create_product/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec create_provider_product(map()) ::
          {:ok, Gamend.Payments.ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
  def create_provider_product(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.create_provider_product/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec create_purchase(Gamend.Accounts.User.t(), Gamend.Payments.ProviderProduct.t(), map()) ::
          {:ok, Gamend.Payments.Purchase.t()} | {:error, Ecto.Changeset.t()}
  def create_purchase(_user, _provider_product, _attrs \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.create_purchase/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec create_steam_checkout(Gamend.Accounts.User.t(), map()) ::
          {:ok,
           %{
             purchase: Gamend.Payments.Purchase.t(),
             provider_transaction_id: String.t() | nil,
             steam_url: String.t() | nil
           }}
          | {:error, term()}
  def create_steam_checkout(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: nil

      _ ->
        raise "Gamend.Payments.create_steam_checkout/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Open Stripe's customer portal for this account: cancel, change card, download
    invoices. `{:error, :no_stripe_customer}` when the account never paid through
    Stripe Checkout.
    
  """
  @spec create_stripe_billing_portal(Gamend.Accounts.User.t(), String.t()) ::
          {:ok, String.t()} | {:error, term()}
  def create_stripe_billing_portal(_user, _return_url) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.create_stripe_billing_portal/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
  @spec create_stripe_checkout(Gamend.Accounts.User.t(), map(), keyword()) ::
          {:ok,
           %{
             purchase: Gamend.Payments.Purchase.t(),
             checkout_url: String.t() | nil,
             provider_session_id: String.t() | nil
           }}
          | {:error, term()}
  def create_stripe_checkout(_user, _attrs, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: nil

      _ ->
        raise "Gamend.Payments.create_stripe_checkout/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether the user has EVER held `key`, active or not. What a once-per-account
    grant (a trial) checks, since the row outlives its end.
    
  """
  @spec entitlement_ever?(Ecto.UUID.t(), String.t()) :: boolean()
  def entitlement_ever?(_user_id, _key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.entitlement_ever?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether `extend_entitlement/3` can give `entitlement` more time.
  """
  @spec entitlement_extendable?(Gamend.Payments.Entitlement.t()) :: boolean()
  def entitlement_extendable?(_entitlement) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.entitlement_extendable?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The entitlement key a purchase of `product` for `subject` grants: the
    product's own, or `"<key>:<subject>"` for a per-subject product.
    
  """
  @spec entitlement_key(Gamend.Payments.Product.t(), String.t() | nil) :: String.t()
  def entitlement_key(_product, _subject) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Payments.entitlement_key/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
          {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
  def extend_entitlement(_id, _days, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.extend_entitlement/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec finalize_steam_purchase(Gamend.Accounts.User.t(), map()) ::
          {:ok, %{purchase: Gamend.Payments.Purchase.t()}} | {:error, term()}
  def finalize_steam_purchase(_user, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.finalize_steam_purchase/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec fulfill_purchase(Gamend.Payments.Purchase.t(), map()) ::
          {:ok, Gamend.Payments.Purchase.t()} | {:error, term()}
  def fulfill_purchase(_purchase, _provider_payload \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.fulfill_purchase/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_product(Ecto.UUID.t()) :: Gamend.Payments.Product.t() | nil
  def get_product(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Payments.Product{
            id: "",
            sku: "",
            title: "",
            description: "",
            kind: "entitlement",
            active: true,
            grant_config: %{},
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Payments.get_product/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_product_by_sku(String.t()) :: Gamend.Payments.Product.t() | nil
  def get_product_by_sku(_sku) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Payments.Product{
            id: "",
            sku: "",
            title: "",
            description: "",
            kind: "entitlement",
            active: true,
            grant_config: %{},
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Payments.get_product_by_sku/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_provider_product(Ecto.UUID.t()) :: Gamend.Payments.ProviderProduct.t() | nil
  def get_provider_product(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_provider_product/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_provider_product(String.t(), String.t()) :: Gamend.Payments.ProviderProduct.t() | nil
  def get_provider_product(_provider, _external_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_provider_product/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_purchase(Ecto.UUID.t()) :: Gamend.Payments.Purchase.t() | nil
  def get_purchase(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_purchase/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_purchase_by_order_id(String.t()) :: Gamend.Payments.Purchase.t() | nil
  def get_purchase_by_order_id(_order_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_purchase_by_order_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The latest purchase of the original transaction: a subscription's
    renewals each validated by the client are a purchase each, all with the
    one original id, so there may be several.
    
  """
  @spec get_purchase_by_provider_original_transaction(String.t(), String.t()) ::
          Gamend.Payments.Purchase.t() | nil
  def get_purchase_by_provider_original_transaction(_provider, _transaction_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_purchase_by_provider_original_transaction/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_purchase_by_provider_transaction(String.t(), String.t()) ::
          Gamend.Payments.Purchase.t() | nil
  def get_purchase_by_provider_transaction(_provider, _transaction_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_purchase_by_provider_transaction/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The user's `key` row, active or not, or `nil`.
  """
  @spec get_user_entitlement_by_key(Ecto.UUID.t(), String.t()) ::
          Gamend.Payments.Entitlement.t() | nil
  def get_user_entitlement_by_key(_user_id, _key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.get_user_entitlement_by_key/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
          {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
  def grant_entitlement(_user_id, _key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.grant_entitlement/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec handle_apple_webhook(binary()) :: {:ok, atom()} | {:error, term()}
  def handle_apple_webhook(_raw_body) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.handle_apple_webhook/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec handle_google_webhook(binary(), binary() | nil) :: {:ok, atom()} | {:error, term()}
  def handle_google_webhook(_raw_body, _authorization_header) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.handle_google_webhook/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Verify, record and handle one Stripe webhook delivery.
    
    Every answer is logged and counted (`payments.webhook`): a refused
    signature at warning (a wrong signing secret refuses every delivery, and
    only the logs say so), a handler that failed at error with the event's id
    and type (Stripe retries it, and it stays unprocessed in `provider_events`
    until one succeeds), and a processed or ignored one at info.
    
  """
  @spec handle_stripe_webhook(binary(), binary() | nil) :: {:ok, atom()} | {:error, term()}
  def handle_stripe_webhook(_raw_body, _signature) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.handle_stripe_webhook/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether the user holds `key` right now: an active row with no end, or an end
    still ahead.
    
    Answered from `entitlement_rows/1`, so a page asking about several keys (a
    paid plan and its trial, on every render) costs one query between changes.
    
  """
  @spec has_entitlement?(Ecto.UUID.t(), String.t()) :: boolean()
  def has_entitlement?(_user_id, _key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.has_entitlement?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_admin_entitlements(keyword()) :: [Gamend.Payments.Entitlement.t()]
  def list_admin_entitlements(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_admin_entitlements/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_admin_products(keyword()) :: [Gamend.Payments.Product.t()]
  def list_admin_products(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_admin_products/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_admin_provider_products(keyword()) :: [Gamend.Payments.ProviderProduct.t()]
  def list_admin_provider_products(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_admin_provider_products/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_admin_purchases(keyword()) :: [Gamend.Payments.Purchase.t()]
  def list_admin_purchases(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_admin_purchases/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Active catalog entries, optionally for one provider or a list of them. Pass
    `:page` and `:page_size` for one page; without them, every entry.
    
  """
  @spec list_catalog(
          String.t() | [String.t()] | nil,
          keyword()
        ) :: [Gamend.Payments.ProviderProduct.t()]
  def list_catalog(_provider \\ nil, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_catalog/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_products(keyword()) :: [Gamend.Payments.Product.t()]
  def list_products(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_products/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_provider_events(keyword()) :: [Gamend.Payments.ProviderEvent.t()]
  def list_provider_events(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_provider_events/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_reconciliation_cursors(keyword()) :: [Gamend.Payments.ReconciliationCursor.t()]
  def list_reconciliation_cursors(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_reconciliation_cursors/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The user's entitlements, by key: active ones only unless
    `include_inactive: true`. Pass `:page` and `:page_size` for one page.
    
  """
  @spec list_user_entitlements(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Payments.Entitlement.t()]
  def list_user_entitlements(_user_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_user_entitlements/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A user's purchases, newest first, whatever their status. One page with
    `:page` (and `:page_size`), else the newest `:limit` (100, at most 250).
    `unpaid: false` leaves out the checkouts that ended with nothing paid.
    
  """
  @spec list_user_purchases(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Payments.Purchase.t()]
  def list_user_purchases(_user_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.list_user_purchases/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Stamp a provider event as fully handled. Only then does a retry of the same
    event id count as a duplicate.
    
  """
  @spec mark_event_processed(Gamend.Payments.ProviderEvent.t()) ::
          {:ok, Gamend.Payments.ProviderEvent.t()} | {:error, Ecto.Changeset.t()}
  def mark_event_processed(_event) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.mark_event_processed/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
          {:ok, [Gamend.Payments.Entitlement.t()]} | {:error, term()}
  def move_purchases(_from_id, _to_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.move_purchases/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
  @spec per_subject?(Gamend.Payments.Product.t()) :: boolean()
  def per_subject?(_product) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.per_subject?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec product_entitlement_key(Gamend.Payments.Product.t()) :: String.t()
  def product_entitlement_key(_product) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Payments.product_entitlement_key/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec provider_adapter_statuses() :: [map()]
  def provider_adapter_statuses() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Payments.provider_adapter_statuses/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A short code for a failure, for a counter's dimension: Stripe's own error
    code when it sent one (`card_declined`, `resource_missing`), the atom for
    ours, never the message.
    
  """
  @spec provider_error_code(term()) :: String.t()
  def provider_error_code(_reason) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Payments.provider_error_code/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The entitlement key a purchase grants (`entitlement_key/2`).
  """
  @spec purchase_entitlement_key(Gamend.Payments.Purchase.t()) :: String.t()
  def purchase_entitlement_key(_purchase) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Payments.purchase_entitlement_key/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec reconcile_stripe_purchase(Gamend.Payments.Purchase.t()) ::
          {:ok, %{purchase: Gamend.Payments.Purchase.t(), result: atom(), stripe_session: map()}}
          | {:error, term()}
  def reconcile_stripe_purchase(_purchase) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.reconcile_stripe_purchase/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec record_provider_event(String.t(), String.t(), String.t(), map(), map()) ::
          {:ok, Gamend.Payments.ProviderEvent.t(), boolean()} | {:error, Ecto.Changeset.t()}
  def record_provider_event(_provider, _event_id, _event_type, _payload, _metadata \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.record_provider_event/5 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Refund the buyer's own purchase (`refundable?/2`). Another account's
    purchase answers `:purchase_not_found`.
    
  """
  @spec refund_stripe_purchase(Gamend.Accounts.User.t(), Ecto.UUID.t()) ::
          {:ok, %{purchase: Gamend.Payments.Purchase.t(), refund: map()}} | {:error, term()}
  def refund_stripe_purchase(_user, _purchase_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.refund_stripe_purchase/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Days after paying in which a buyer can refund; 0 when self-serve refunds are off.
  """
  @spec refund_window_days() :: non_neg_integer()
  def refund_window_days() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Payments.refund_window_days/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A store renewed a subscription already sold (Apple's `DID_RENEW`, a Play
    renewal): the purchase's `expires_at` moved on, and the entitlement it
    granted follows it. `fulfill_purchase/2` grants once, so without this the
    entitlement ended with the first period while the store kept charging.
    Leaves alone a row that already runs as long or longer (a lifetime bought
    since, another store's longer period) and a purchase not completed.
    
  """
  @spec renew_purchase_entitlement(Gamend.Payments.Purchase.t()) :: :ok | {:error, term()}
  def renew_purchase_entitlement(_purchase) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Payments.renew_purchase_entitlement/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Hand a purchase back after a dispute the seller won: the purchase completes
    again and its entitlements are active again, with the end they had. Only a
    purchase a dispute revoked (`metadata["revocation_reason"]` a
    `charge.dispute.*` event) — a refund is final. `{:ok, :unchanged}` for any
    other.
    
  """
  @spec restore_purchase(Gamend.Payments.Purchase.t(), map()) ::
          {:ok, Gamend.Payments.Purchase.t()} | {:ok, :unchanged} | {:error, term()}
  def restore_purchase(_purchase, _payload \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.restore_purchase/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Takes back a cancellation scheduled for the period end, so the
    subscription renews again. Stripe refuses it once the subscription ended.
    
  """
  @spec resume_stripe_subscription(Gamend.Accounts.User.t(), Ecto.UUID.t()) ::
          {:ok,
           %{
             purchase: Gamend.Payments.Purchase.t(),
             entitlement: Gamend.Payments.Entitlement.t(),
             stripe_subscription: map()
           }}
          | {:error, term()}
  def resume_stripe_subscription(_user, _entitlement_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.resume_stripe_subscription/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Revenue for the admin payments page, per currency (amounts never add across
    currencies): `lifetime`, `this_month`, `last_month` and `last_30_days`
    totals, the last 12 calendar months oldest first, and lifetime totals by
    provider and by product. Each total is `%{sales, renewals, refunds, gross,
    refunded, net}`: counts, then amounts in the smallest unit.
    
    Options: `environment:` (`"production"` by default, `:all` for every one),
    `now:`.
    
  """
  @spec revenue_summary(keyword()) :: map()
  def revenue_summary(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Payments.revenue_summary/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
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
          {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
  def revoke_entitlement(_user_id, _key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.revoke_entitlement/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec revoke_purchase(Gamend.Payments.Purchase.t(), map()) ::
          {:ok, Gamend.Payments.Purchase.t()} | {:error, term()}
  def revoke_purchase(_purchase, _attrs \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.revoke_purchase/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec stripe_config_status() :: map()
  def stripe_config_status() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Payments.stripe_config_status/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The Stripe customer this account has paid as, or nil: the newest Stripe
    purchase whose stored checkout session names one. Stripe creates the customer
    at checkout (subscriptions always; one-off payments since
    `customer_creation: "always"`), and `checkout.session.completed` stores the
    session on the purchase.
    
  """
  @spec stripe_customer_id(Gamend.Accounts.User.t()) :: String.t() | nil
  def stripe_customer_id(_user) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.stripe_customer_id/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Whether the buyer can refund `purchase` themselves now: a completed Stripe
    purchase of an entitlement or a subscription, paid within the window, not
    refunded yet, and the buyer's own refunds not used up
    (`self_refunds_per_account`). A subscription still in a free trial has paid
    nothing. Reads the row, and the buyer's other purchases only when the row
    passes; the refund checks the window again against Stripe's own payment
    date.
    
  """
  @spec stripe_refundable?(Gamend.Payments.Purchase.t(), DateTime.t()) :: boolean()
  def stripe_refundable?(_purchase, _now \\ DateTime.utc_now(:second)) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Payments.stripe_refundable?/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The subject a purchase's or a checkout's `metadata` names, or nil.
  """
  @spec subject(map() | nil) :: String.t() | nil
  def subject(_arg1) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Payments.subject/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec update_product(Gamend.Payments.Product.t(), map()) ::
          {:ok, Gamend.Payments.Product.t()} | {:error, Ecto.Changeset.t()}
  def update_product(_product, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.update_product/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec update_provider_product(Gamend.Payments.ProviderProduct.t(), map()) ::
          {:ok, Gamend.Payments.ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
  def update_provider_product(_provider_product, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.update_provider_product/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec validate_store_purchase(Gamend.Accounts.User.t(), String.t(), map()) ::
          {:ok, %{purchase: Gamend.Payments.Purchase.t(), seen_before: boolean()}}
          | {:error, term()}
  def validate_store_purchase(_user, _provider, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Payments.validate_store_purchase/3 is a stub - only available at runtime on Gamend"
    end
  end
end
