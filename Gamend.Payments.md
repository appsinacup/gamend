# `Gamend.Payments`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/payments.ex#L1)

Payment catalog, purchase ledger, and entitlements.

Provider-specific integrations validate or create transactions, but this
context remains the source of truth for what a user owns inside the game.

# `admin_refund_stripe_purchase`

# `admin_stats`

# `admin_stripe_refundable?`

# `cancel_stripe_subscription_at_period_end`

# `change_stripe_subscription`

# `count_catalog`

```elixir
@spec count_catalog(String.t() | [String.t()] | nil) :: non_neg_integer()
```

Counts `list_catalog/2`'s entries.

# `count_entitlements`

# `count_products`

# `count_provider_events`

# `count_provider_products`

# `count_purchases`

# `count_reconciliation_cursors`

# `count_user_entitlements`

```elixir
@spec count_user_entitlements(Ecto.UUID.t(), keyword()) :: non_neg_integer()
```

Counts `list_user_entitlements/2`'s entitlements; takes `:include_inactive`.

# `count_user_purchases`

```elixir
@spec count_user_purchases(Ecto.UUID.t(), keyword()) :: non_neg_integer()
```

Counts `list_user_purchases/2`'s purchases; takes `:unpaid`.

# `create_product`

```elixir
@spec create_product(map()) ::
  {:ok, Gamend.Payments.Product.t()} | {:error, Ecto.Changeset.t()}
```

# `create_provider_product`

```elixir
@spec create_provider_product(map()) ::
  {:ok, Gamend.Payments.ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
```

# `create_purchase`

```elixir
@spec create_purchase(
  Gamend.Accounts.User.t(),
  Gamend.Payments.ProviderProduct.t(),
  map()
) ::
  {:ok, Gamend.Payments.Purchase.t()} | {:error, Ecto.Changeset.t()}
```

# `create_steam_checkout`

```elixir
@spec create_steam_checkout(Gamend.Accounts.User.t(), map()) ::
  {:ok,
   %{
     purchase: Gamend.Payments.Purchase.t(),
     provider_transaction_id: String.t() | nil,
     steam_url: String.t() | nil
   }}
  | {:error, term()}
```

# `create_stripe_billing_portal`

# `create_stripe_checkout`

# `entitlement_ever?`

```elixir
@spec entitlement_ever?(Ecto.UUID.t(), String.t()) :: boolean()
```

Whether the user has EVER held `key`, active or not. What a once-per-account
grant (a trial) checks, since the row outlives its end.

# `entitlement_extendable?`

```elixir
@spec entitlement_extendable?(Gamend.Payments.Entitlement.t()) :: boolean()
```

Whether `extend_entitlement/3` can give `entitlement` more time.

# `entitlement_key`

```elixir
@spec entitlement_key(Gamend.Payments.Product.t(), String.t() | nil) :: String.t()
```

The entitlement key a purchase of `product` for `subject` grants: the
product's own, or `"<key>:<subject>"` for a per-subject product.

# `extend_entitlement`

```elixir
@spec extend_entitlement(Ecto.UUID.t(), pos_integer(), keyword()) ::
  {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
```

Give an entitlement `days` more: after its end while it is still running,
from now once it has ended or been revoked, which makes it active again. A
trial lengthened by support, a reward renewed.

Only a granted row with an end (`entitlement_extendable?/1`). A row a
purchase made answers `{:error, :purchased}`, since its provider's next sync
would set the end back; a row with no end, `{:error, :no_end}`; no row,
`{:error, :entitlement_not_found}`.

Options: `:metadata`, a map merged into the row's (`%{"extended_by" => id}`);
`:notify`, as for `grant_entitlement/3`.

# `finalize_steam_purchase`

```elixir
@spec finalize_steam_purchase(Gamend.Accounts.User.t(), map()) ::
  {:ok, %{purchase: Gamend.Payments.Purchase.t()}} | {:error, term()}
```

# `fulfill_purchase`

```elixir
@spec fulfill_purchase(Gamend.Payments.Purchase.t(), map()) ::
  {:ok, Gamend.Payments.Purchase.t()} | {:error, term()}
```

# `get_product`

```elixir
@spec get_product(Ecto.UUID.t()) :: Gamend.Payments.Product.t() | nil
```

# `get_product_by_sku`

```elixir
@spec get_product_by_sku(String.t()) :: Gamend.Payments.Product.t() | nil
```

# `get_provider_product`

```elixir
@spec get_provider_product(Ecto.UUID.t()) :: Gamend.Payments.ProviderProduct.t() | nil
```

# `get_provider_product`

```elixir
@spec get_provider_product(String.t(), String.t()) ::
  Gamend.Payments.ProviderProduct.t() | nil
```

# `get_purchase`

```elixir
@spec get_purchase(Ecto.UUID.t()) :: Gamend.Payments.Purchase.t() | nil
```

# `get_purchase_by_order_id`

```elixir
@spec get_purchase_by_order_id(String.t()) :: Gamend.Payments.Purchase.t() | nil
```

# `get_purchase_by_provider_original_transaction`

```elixir
@spec get_purchase_by_provider_original_transaction(String.t(), String.t()) ::
  Gamend.Payments.Purchase.t() | nil
```

The latest purchase of the original transaction: a subscription's
renewals each validated by the client are a purchase each, all with the
one original id, so there may be several.

# `get_purchase_by_provider_transaction`

```elixir
@spec get_purchase_by_provider_transaction(String.t(), String.t()) ::
  Gamend.Payments.Purchase.t() | nil
```

# `get_user_entitlement_by_key`

```elixir
@spec get_user_entitlement_by_key(Ecto.UUID.t(), String.t()) ::
  Gamend.Payments.Entitlement.t() | nil
```

The user's `key` row, active or not, or `nil`.

# `grant_entitlement`

```elixir
@spec grant_entitlement(Ecto.UUID.t(), String.t(), keyword()) ::
  {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
```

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

# `handle_apple_webhook`

# `handle_google_webhook`

# `handle_stripe_webhook`

# `has_entitlement?`

```elixir
@spec has_entitlement?(Ecto.UUID.t(), String.t()) :: boolean()
```

Whether the user holds `key` right now: an active row with no end, or an end
still ahead.

Answered from `entitlement_rows/1`, so a page asking about several keys (a
paid plan and its trial, on every render) costs one query between changes.

# `list_admin_entitlements`

# `list_admin_products`

# `list_admin_provider_products`

# `list_admin_purchases`

# `list_catalog`

```elixir
@spec list_catalog(String.t() | [String.t()] | nil, keyword()) :: [
  Gamend.Payments.ProviderProduct.t()
]
```

Active catalog entries, optionally for one provider or a list of them. Pass
`:page` and `:page_size` for one page; without them, every entry.

# `list_products`

```elixir
@spec list_products(keyword()) :: [Gamend.Payments.Product.t()]
```

# `list_provider_events`

# `list_reconciliation_cursors`

# `list_user_entitlements`

```elixir
@spec list_user_entitlements(Ecto.UUID.t(), keyword()) :: [
  Gamend.Payments.Entitlement.t()
]
```

The user's entitlements, by key: active ones only unless
`include_inactive: true`. Pass `:page` and `:page_size` for one page.

# `list_user_purchases`

```elixir
@spec list_user_purchases(Ecto.UUID.t(), keyword()) :: [Gamend.Payments.Purchase.t()]
```

A user's purchases, newest first, whatever their status. One page with
`:page` (and `:page_size`), else the newest `:limit` (100, at most 250).
`unpaid: false` leaves out the checkouts that ended with nothing paid.

# `mark_event_processed`

```elixir
@spec mark_event_processed(Gamend.Payments.ProviderEvent.t()) ::
  {:ok, Gamend.Payments.ProviderEvent.t()} | {:error, Ecto.Changeset.t()}
```

Stamp a provider event as fully handled. Only then does a retry of the same
event id count as a duplicate.

# `move_purchases`

```elixir
@spec move_purchases(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, [Gamend.Payments.Entitlement.t()]} | {:error, term()}
```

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

# `per_subject?`

```elixir
@spec per_subject?(Gamend.Payments.Product.t()) :: boolean()
```

Whether a product is sold once per subject rather than once per user
(`grant_config["per_subject"]`): a subscription per hosted server, a pass
per character. Its entitlement is `"<key>:<subject>"`, the subject being
the purchase's `metadata["subject"]`, so one user may hold it for several
subjects. Plan upgrades (`Upgrades`) never apply to one.

`"per_subject": "purchase"` is a product whose every purchase is its own (a
gift bought for a friend, again and again). A checkout still names the
subject; an app store's receipt names none, so the server makes one from
the receipt.

# `product_entitlement_key`

```elixir
@spec product_entitlement_key(Gamend.Payments.Product.t()) :: String.t()
```

# `provider_adapter_statuses`

# `provider_error_code`

```elixir
@spec provider_error_code(term()) :: String.t()
```

A short code for a failure, for a counter's dimension: Stripe's own error
code when it sent one (`card_declined`, `resource_missing`), the atom for
ours, never the message.

# `purchase_entitlement_key`

```elixir
@spec purchase_entitlement_key(Gamend.Payments.Purchase.t()) :: String.t()
```

The entitlement key a purchase grants (`entitlement_key/2`).

# `reconcile_stripe_purchase`

# `record_provider_event`

```elixir
@spec record_provider_event(String.t(), String.t(), String.t(), map(), map()) ::
  {:ok, Gamend.Payments.ProviderEvent.t(), boolean()}
  | {:error, Ecto.Changeset.t()}
```

# `refund_stripe_purchase`

# `refund_window_days`

# `renew_purchase_entitlement`

```elixir
@spec renew_purchase_entitlement(Gamend.Payments.Purchase.t()) ::
  :ok | {:error, term()}
```

A store renewed a subscription already sold (Apple's `DID_RENEW`, a Play
renewal): the purchase's `expires_at` moved on, and the entitlement it
granted follows it. `fulfill_purchase/2` grants once, so without this the
entitlement ended with the first period while the store kept charging.
Leaves alone a row that already runs as long or longer (a lifetime bought
since, another store's longer period) and a purchase not completed.

# `restore_purchase`

```elixir
@spec restore_purchase(Gamend.Payments.Purchase.t(), map()) ::
  {:ok, Gamend.Payments.Purchase.t()} | {:ok, :unchanged} | {:error, term()}
```

Hand a purchase back after a dispute the seller won: the purchase completes
again and its entitlements are active again, with the end they had. Only a
purchase a dispute revoked (`metadata["revocation_reason"]` a
`charge.dispute.*` event) — a refund is final. `{:ok, :unchanged}` for any
other.

# `resume_stripe_subscription`

# `revenue_summary`

# `revoke_entitlement`

```elixir
@spec revoke_entitlement(Ecto.UUID.t(), String.t(), keyword()) ::
  {:ok, Gamend.Payments.Entitlement.t()} | {:error, term()}
```

End a granted entitlement now: a trial cut short, a reward taken back.
The one `(user, key)` row turns `revoked` at once, its `metadata` merged
with `:metadata` (e.g. `%{"revocation_reason" => "upgraded"}`); the row
stays, so `entitlement_ever?/2` still answers true. A grant afterwards
makes it active again.

A row a purchase made answers `{:error, :purchased}`: its purchase ends it
(`revoke_purchase/2`), or the provider's next sync would bring it back.
No row answers `{:error, :entitlement_not_found}`.

# `revoke_purchase`

```elixir
@spec revoke_purchase(Gamend.Payments.Purchase.t(), map()) ::
  {:ok, Gamend.Payments.Purchase.t()} | {:error, term()}
```

# `stripe_config_status`

# `stripe_customer_id`

# `stripe_refundable?`

# `subject`

```elixir
@spec subject(map() | nil) :: String.t() | nil
```

The subject a purchase's or a checkout's `metadata` names, or nil.

# `update_product`

```elixir
@spec update_product(Gamend.Payments.Product.t(), map()) ::
  {:ok, Gamend.Payments.Product.t()} | {:error, Ecto.Changeset.t()}
```

# `update_provider_product`

```elixir
@spec update_provider_product(Gamend.Payments.ProviderProduct.t(), map()) ::
  {:ok, Gamend.Payments.ProviderProduct.t()} | {:error, Ecto.Changeset.t()}
```

# `validate_store_purchase`

```elixir
@spec validate_store_purchase(Gamend.Accounts.User.t(), String.t(), map()) ::
  {:ok, %{purchase: Gamend.Payments.Purchase.t(), seen_before: boolean()}}
  | {:error, term()}
```

---

*Consult [api-reference.md](api-reference.md) for complete listing*
