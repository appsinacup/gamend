---
icon: hero-credit-card-solid
---

# Payments

Payments use a server-side ledger. Clients may start purchases through Stripe Checkout, App Store, Play Store, or Steam, but grants happen only after server validation or a signed provider webhook.

## Core concepts

- **Products:** Internal catalog rows such as coins, subscriptions, battle passes, or DLC.
- **Provider SKUs:** Provider-specific mappings, for example Stripe price IDs or store product IDs.
- **Purchases:** Provider transactions tracked by user, product, status, environment, and raw payload.
- **Entitlements:** Durable unlocks created from fulfilled purchases and revoked on refund/dispute.
- **Consumables:** One-time rewards such as coins or item packs. Grant these in hooks so your game economy stays the source of truth.

## Stripe sandbox and live mode

GAMEND_PAYMENTS_ENVIRONMENT is the global payment mode. Use sandbox for non-real provider flows, and production only when ready to charge real payment methods.

```bash
# Stripe sandbox mode (Stripe test keys)
GAMEND_PAYMENTS_ENVIRONMENT=sandbox
GAMEND_PAYMENTS_STRIPE_SANDBOX_SECRET_KEY=sk_test_...
GAMEND_PAYMENTS_STRIPE_SANDBOX_WEBHOOK_SECRET=whsec_...
# Stripe live mode
GAMEND_PAYMENTS_ENVIRONMENT=production
GAMEND_PAYMENTS_STRIPE_PRODUCTION_SECRET_KEY=sk_live_...
GAMEND_PAYMENTS_STRIPE_PRODUCTION_WEBHOOK_SECRET=whsec_...
```

- Copy the Stripe API secret key from `Developers / Workbench > API keys`. Use a `sk_test_...` key for sandbox and a `sk_live_...` key for production.
- The webhook secret is not the API key. Copy the webhook signing secret from the Stripe webhook endpoint details after the endpoint exists.
- The server pins its Stripe API version (`2025-11-17.clover`, the SDK's own); the webhook endpoint should use the same version.
- Live secret keys may be shown only once when created. Store them in deployment secrets or environment variables, never in source control.
- `GAMEND_PAYMENTS_STRIPE_MANAGED_PAYMENTS=true` sells through Stripe Managed Payments, with Stripe as merchant of record (it charges and remits the buyer's VAT). Accept its terms and set a tax code on every product in the Stripe Dashboard first.

### Create a Stripe webhook endpoint

1. Open Stripe Dashboard `Developers / Workbench > Webhooks`.
2. Click Add endpoint.
3. Set endpoint URL to `https://your-domain.com/api/v1/payments/webhooks/stripe`.
4. For API version, choose `2025-11-17.clover`, the version the server pins. Checkout requests use stripity_stripe with the same API version.
5. Select only the events this server handles:

```text
checkout.session.completed
checkout.session.async_payment_succeeded
checkout.session.async_payment_failed
checkout.session.expired
customer.subscription.updated
customer.subscription.deleted
charge.succeeded
charge.refunded
refund.created
refund.updated
charge.refund.updated
charge.dispute.created
charge.dispute.funds_withdrawn
charge.dispute.closed
```

6. Save the endpoint.
7. Open endpoint details and copy the signing secret starting with `whsec_...`.
8. Set `GAMEND_PAYMENTS_STRIPE_SANDBOX_WEBHOOK_SECRET` or `GAMEND_PAYMENTS_STRIPE_PRODUCTION_WEBHOOK_SECRET` to that value, matching `GAMEND_PAYMENTS_ENVIRONMENT`.

Do not enable all Stripe events. Extra events add webhook traffic, stored provider events, retries, and logs without changing purchase fulfillment.

refund.failed is not enabled by default because a failed refund does not mean access should be automatically regranted; add that only with an explicit ops policy.

Do not choose Latest API version. An event in another Stripe release is still handled, but it reads other shapes and the server logs a warning; a webhook endpoint's version is set when it is created, so changing it means a new endpoint with a new signing secret.

```text
# Local testing with Stripe CLI
stripe listen --forward-to localhost:4000/api/v1/payments/webhooks/stripe

# Use printed whsec_... as GAMEND_PAYMENTS_STRIPE_SANDBOX_WEBHOOK_SECRET
```

Detected Stripe mode and masked provider variables are visible in [Admin > Payments](/admin/payments), under the providers.

Stripe docs: [API keys](https://docs.stripe.com/keys),
[authentication](https://docs.stripe.com/api/authentication),
[webhooks](https://docs.stripe.com/webhooks).

## Stripe Checkout setup

1. Create products and prices in Stripe Dashboard.
2. Create matching internal products in Admin > Payments.
3. Create provider SKUs with provider `stripe` and external ID `price_...`. Use the Stripe Price ID, not the Stripe Product ID.
4. Client calls `POST /api/v1/payments/checkout/stripe` with `product_sku` or `provider_product_id`.
5. Stripe sends signed events to `POST /api/v1/payments/webhooks/stripe`.
6. Server completes, refunds, or revokes purchase from webhook state.

Entitlement and subscription products are buy-once while active: checkout quantity must be 1, and users with an active grant or in-progress checkout cannot start another checkout for that product. Consumables can be bought repeatedly.

The one exception is an upgrade (`Gamend.Payments.Upgrades`). A user who holds the entitlement by a running Stripe subscription can buy a longer product with the same entitlement key: a one-off entitlement (lifetime), or a subscription whose `grant_config.duration_seconds` is longer (monthly to yearly). Once the new purchase is fulfilled it holds the entitlement, and the old subscription ends:

- A subscription bought this way is first charged when the old one's paid period ends (the checkout's `trial_end`, at least 48 hours away). The old one is set to cancel at that period end, and nothing is refunded.
- Anything else (lifetime, or a period ending within 48 hours) cancels the old subscription now and refunds the unused part of its last payment, pro rata by time.

A Stripe error there is logged and retried by the hourly sweeper. A shorter or equal plan, a grant with no purchase, and another provider's subscription still answer `already_owned`.

Changing to another product of the same period (a bigger hosted server, a higher tier of a monthly plan) is not a checkout: `Gamend.Payments.change_stripe_subscription/4` moves the running subscription to the new product's Stripe price. Stripe prorates and invoices at once, so a dearer product is charged its difference for the rest of the period now and a cheaper one leaves a credit for the next invoices; a card that is declined changes nothing. `end_trial: true` ends a trial and charges the new product in full from today. The purchase and its entitlement then belong to the new product: the row keeps its id and period and moves to the new key (with the subject, for a `per_subject` product). Both products must be Stripe subscriptions with the same `duration_seconds`, currency and `per_subject`, and the subscription `active` or `trialing`. A price changed in the Stripe Dashboard or portal is followed the same way from `customer.subscription.updated`.

A Stripe checkout the player left open (Back from the payment page, a closed tab, a switch from the yearly plan to lifetime) does not hold the next one: a new Stripe checkout for the same entitlement expires the open session at Stripe, cancels its purchase and goes ahead. A session paid meanwhile is never cancelled; it is fulfilled and the new checkout answers `already_owned`, and one whose payment is still clearing answers `purchase_already_in_progress`. An open purchase from another provider (Steam) still refuses. Every Checkout Session expires 31 minutes after it is created, not Stripe's default 24 hours.

Checkout answers `{"data": {"purchase": ..., "checkout_url": ..., "provider_session_id": ...}}`. A refusal is a code: `quantity_not_allowed` (400); `already_owned` or `purchase_already_in_progress` (409); a `*_not_found` product (404); `stripe_not_configured` and every other `*_not_configured` (503), because the server is missing something, not the request. The catalog (`GET /api/v1/payments/catalog`) and the player's entitlements (`GET /api/v1/payments/entitlements`) are pages, and so is what they bought, newest first (`GET /api/v1/payments/purchases`).

A product with `grant_config.per_subject: true` is held once per subject (a hosted server, a character), named by the checkout's `metadata.subject`: its entitlement is `<key>:<subject>`. With `per_subject: "purchase"` every purchase is its own, so a player can buy it again and again and refund each one (a gift for a friend). An app store's receipt names no subject, so the server makes one from the receipt. Sell it as a consumable in App Store Connect and Play Console, and have the app consume it.

`POST /api/v1/payments/stripe/portal` answers `{"data": {"portal_url": ...}}`, a short-lived link to Stripe's own page, where the player cancels a subscription, changes the card and reads invoices. Open it in a browser. A player who never paid through Stripe gets `no_stripe_customer` (404). Refunds stay on the website's account page.

A host that sells on its own page leaves the Stripe checkout out of its router (`except: [:stripe_checkout]` on `gamend_api_routes`). Its catalog still names every Stripe row, so a client could pick a price meant for another region. `payments_catalog: :stores` keeps the catalog for an app's store buttons and lists only the app stores' rows (Apple, Google, Steam): a `provider` outside them lists nothing. `except: [:payments_catalog]` leaves it out altogether.

A client hears its purchases and entitlements move live on the user channel: `purchase_updated` (a purchase fulfilled, revoked or restored, whichever provider's webhook or validation did it) and `entitlement_changed` (granted, extended, renewed, revoked), each carrying the row as the REST answers it, so a game unlocks the moment a payment lands on another device or a store's server notification arrives ([realtime](/docs/realtime)).

Apple, Google, Steam, and Stripe products that unlock the same thing must point to the same internal product, or their internal products must share the same grant_config.entitlement_key. Ownership checks use that entitlement key across providers.

Each checkout carries the site's name, logo and `brand_color` from its theme (see Theme, *Stripe Checkout's look*), so several sites sharing one Stripe account each sell under their own look; the portal, receipts and invoices keep the account's Branding settings. Give each site its own webhook endpoint. Stripe sends every endpoint every event, so each checkout's metadata says which site opened it (`gamend_origin`, a hash of that site's webhook secret), and a site ignores another's checkouts instead of refusing them.

Currency display is handled by Stripe Checkout. Enable Stripe Adaptive Pricing in Stripe Dashboard, or configure multi-currency Prices with currency options. The provider SKU still stores the Stripe Price ID.

```json
{
  "product_sku": "coins_100",
  "success_url": "https://your-game.example/payments/success",
  "cancel_url": "https://your-game.example/payments/cancel"
}
```

## User store and downloads

Authenticated users can open /store to test browser purchases. Stripe rows start Checkout; Apple, Google, and Steam rows remain platform-SDK/API flows.

- `/users/settings?tab=payments` shows order history, active entitlements, Stripe subscription cancellation, refunds within the refund window, and downloads.
- Consumables such as coin packs stay visible in purchase history. Use after_purchase_fulfilled/1 to grant coins or items in your game hooks.

```json
{
  "entitlement_key": "premium",
  "duration_seconds": 2592000
}
```

Stripe subscription entitlements stay active while the subscription auto-renews. The account page shows Renews with Stripe current_period_end when known, Auto-renews when no provider period end is stored yet, and Cancels after cancel_at_period_end is scheduled.

A renewal that fails (`past_due`) keeps the entitlement `GAMEND_PAYMENTS_STRIPE_PAST_DUE_GRACE_DAYS` (7) past the period it paid for while Stripe retries the card; an `unpaid`, `incomplete` or `paused` subscription keeps none. Stripe moves a subscription to its next period, still `active`, about an hour before it charges for it, so that status is not counted as payment. A period is paid for when its charge succeeds (`charge.succeeded`, traced to the invoice it paid), when the subscription comes back to `active` from a status that owed, or when Stripe goes on to the period after it. Set Stripe's failed-payment setting to cancel the subscription when the retries run out.

Cancel renewal calls Stripe and schedules cancellation at period end; it does not revoke access immediately. If a subscription shows no expiry, configure Stripe subscription webhook events and use Admin > Payments > Reconcile Stripe to backfill period data. duration_seconds is only a fallback for custom/non-Stripe flows.

A guest who signs in to an account they already have brings their purchases along: each becomes the account's, so its subscription keeps renewing for the account, and where both hold the same entitlement key the row that lasts longer stays ([Authentication](/docs/authentication#a-guest-who-signs-in)).

Deleting an account cancels its Stripe subscriptions at once, with no refund, through a job that retries while Stripe is unreachable. Its purchases stay as the record of the sale, and later Stripe events about them are ignored.

```json
{
  "entitlement_key": "starter_pack",
  "download": {
    "asset_key": "starter_pack.zip",
    "filename": "starter_pack.zip"
  }
}
```

Download assets are served from the payment downloads directory or priv/downloads. Asset keys must be file names, and only active entitlement owners can download.

## Refunds, disputes and reversals

Stripe refund and dispute events are callbacks. When one takes effect it updates the purchase and revokes the entitlements created by that purchase; otherwise it is ignored.

| Event | Takes effect when | Result |
|---|---|---|
| `charge.refunded` | the charge is refunded in full (a partial refund is not a revocation) | Purchase marked refunded; entitlements revoked |
| `refund.created`, `refund.updated`, `charge.refund.updated` | the refund's status is `succeeded` (a pending, failed or cancelled refund changes nothing) | Purchase marked refunded; entitlements revoked |
| `charge.dispute.created` | always | Purchase marked revoked; entitlements revoked |
| `charge.dispute.funds_withdrawn` | always | Purchase marked revoked; entitlements revoked |
| `charge.dispute.closed` | the dispute was won (`won`, `warning_closed`) | A purchase the dispute revoked is restored, with its entitlements |

### Refunding from the site

A buyer refunds a Stripe purchase from the account page (`/users/settings?tab=payments`, Refund) within `GAMEND_PAYMENTS_REFUND_WINDOW_DAYS` of paying (14 by default; 0 turns it off), and at most `GAMEND_PAYMENTS_SELF_REFUNDS_PER_ACCOUNT` times over the account's life (1 by default; 0 for no limit), so buy, use and refund cannot repeat; past it the Refund button refuses (`refund_limit_reached`). An admin refunds any Stripe purchase from Admin > Payments, with no window. The refund is always in full.

| Purchase | What happens at Stripe |
|---|---|
| Entitlement (one-off) | The payment is refunded |
| Subscription | It is cancelled now (no proration credit), then its latest invoice's payment is refunded |
| Consumable | Admin only: coins are spent the moment they land |

- **Nothing is revoked by the refund call.** The webhooks above end the purchase, as for a refund made in the Dashboard: `charge.refunded` or the refund's own events (the refund carries `metadata.purchase_id`) for a one-off payment, `customer.subscription.deleted` for a subscription. Subscribe to them.
- **The window runs from the last payment.** A one-off purchase from when it was fulfilled; a subscription from its current period start (a renewal, or the first charge after a trial), checked again against the invoice's `paid_at` before anything changes. A subscription still `trialing` has paid nothing and shows no Refund.
- **Once.** The request and the refund are recorded in the purchase's `metadata["stripe_refund"]` (`requested_at`, `by`, `refund_id`, `amount`, `refunded_at`); a recorded refund or a `refunded` purchase refuses, the refund's idempotency key is `refund-<purchase id>`, and Stripe refuses to refund a refunded payment again.
- **Cancel first.** If the refund then fails, the subscription is already over (nothing renews) and the Refund button stays, so a retry finishes it. Every refusal and failure is logged with its reason.

Recommended webhook events also include `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.async_payment_failed`, `checkout.session.expired`, `customer.subscription.updated`, `customer.subscription.deleted`, and `charge.succeeded`.

## Refusing a sale

`before_purchase(user, product)` runs on every provider path before the player
is charged: return `{:error, reason}` and no money moves. Use it for the
conditions only the game knows: an account with no identity, whose entitlement
would be stranded on one device; a region you do not ship to; a banned player.

Refusing *after* the charge is not an option: the money has already moved, so
declining to fulfil takes payment and gives nothing back.

## Play Store, App Store and Steam

Google, Apple, and Steam adapters are built in. They store normalized validation results in the same purchases, entitlements, and provider event tables.

`POST /api/v1/payments/validate/<provider>` answers what the receipt is to this account:

| The receipt | Answer |
|---|---|
| New | `200`, `seen_before: false`: a purchase, fulfilled when the store says it is paid |
| Already validated by this account (a retry, two sends at once) | `200`, `seen_before: true`: the same purchase. One left `pending` although the store now says it is paid is fulfilled then |
| For an entitlement with a checkout still open | `200`: the store has charged and the checkout has not, so an open Stripe one is closed and the receipt is granted |
| Held by another account: the same transaction, or any transaction of the same subscription (its original transaction id) | `409 receipt_already_used` |

A subscription belongs to the first account that validated it, even when two accounts send two of its renewals at the same moment: the check and the insert run under one lock per original transaction, so only one of them gets it. Every renewal its owner validates is a purchase of its own.

A renewal the store tells the server about (Apple's `DID_RENEW`, Google's `SUBSCRIPTION_RENEWED` and every other subscription notification) moves the purchase's expiry and the entitlement's with it, so the player keeps the entitlement with no client open (`Payments.renew_purchase_entitlement/1`). Google's notification carries no state, so the server reads the subscription again before it changes anything.

### Test purchases on a production server

Apple's sandbox and TestFlight, and Google's license testers, buy with no money. On a server with `GAMEND_PAYMENTS_ENVIRONMENT=production` such a purchase is kept as `failed` and grants nothing, and a renewal notification for it does not fulfil it either. A sandbox server grants every one.

App Review buys in the sandbox against your production server, and a purchase that unlocks nothing gets the app rejected. Name the accounts whose test purchases should grant:

```bash
GAMEND_PAYMENTS_SANDBOX_ACCOUNTS=review@example.com,tester@example.com
```

An account named after its test purchase was refused gets it when the app validates the receipt again. Give App Review the first account's email and password in the review notes. Admin > Payments shows how many accounts are named, never their emails.

### Google Play

```bash
GAMEND_PAYMENTS_ENVIRONMENT=sandbox
GAMEND_PAYMENTS_GOOGLE_PLAY_PACKAGE_NAME=com.example.game
GAMEND_PAYMENTS_GOOGLE_PLAY_SERVICE_ACCOUNT_JSON='{"type": "service_account", "client_email": "...", "private_key": "...", ...}'
GAMEND_PAYMENTS_GOOGLE_PLAY_RTDN_TOKEN=shared_push_token
GAMEND_PAYMENTS_GOOGLE_PLAY_AUTO_ACKNOWLEDGE=true
```

1. Create provider SKUs with provider `google` and external ID equal to the Play product ID.
2. Client validates purchases with `POST /api/v1/payments/validate/google` using `product_id` and `purchase_token`. A product whose kind is `subscription` is checked with the subscriptions API by itself; `purchase_type: "subscription"` says it for a SKU the server does not know.
3. A subscription is granted while Google says it is active, in its grace period, or cancelled with time left: a cancelled one keeps the entitlement until the period it paid for ends. On hold grants nothing yet, and expired revokes.
4. With `AUTO_ACKNOWLEDGE` on, the server acknowledges for the client, so one that crashes before its own acknowledgement does not lose the purchase to Play's three-day refund. A purchase, one-time product or subscription, is acknowledged once it is granted, never before: one the server refuses is left unacknowledged, and Play refunds it. An acknowledgement that fails refuses nothing; a revalidation tries again, and for a subscription its next notification does too.
5. Real-time developer notifications: a Pub/Sub topic that Play publishes to (`google-play-developer-notifications@system.gserviceaccount.com` as Pub/Sub Publisher), and a **push** subscription to `https://your.host/api/v1/payments/webhooks/google?token=<GAMEND_PAYMENTS_GOOGLE_PLAY_RTDN_TOKEN>`. Pub/Sub cannot send a header of yours, so the token goes in the URL. Leave **Enable authentication** off: with it on, Pub/Sub sends its own `Authorization` header, which is read instead of the token and refused. Leave payload unwrapping off. Name the topic in Play Console's monetization setup and press **Send test message**: the endpoint answers `200`.

A plan change, or a resubscribe made in Play's own subscription center, mints a new purchase token linked to the old one. Each token is a purchase of its own, so the new token's notifications find their purchase. When the app never sees the new token, its first notification validates it for the account that held the old one.

A store has charged for a receipt before the server sees it, so a receipt for an entitlement the player holds is refused (`already_owned`) only when it has nothing to do with the plan they hold it by. A renewal (the same original transaction), a plan change (its linked token) and a longer plan (lifetime over a monthly) are granted.

Google docs:
[purchases.products](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.products/get),
[purchases.subscriptionsv2](https://developers.google.com/android-publisher/api-ref/rest/v3/purchases.subscriptionsv2/get),
[real-time developer notifications](https://developer.android.com/google/play/billing/rtdn-reference).

### App Store

```bash
GAMEND_PAYMENTS_ENVIRONMENT=sandbox
GAMEND_PAYMENTS_APPLE_BUNDLE_ID=com.example.game
GAMEND_PAYMENTS_APPLE_ISSUER_ID=app_store_server_api_issuer_id
GAMEND_PAYMENTS_APPLE_KEY_ID=app_store_server_api_key_id
GAMEND_PAYMENTS_APPLE_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----
MIGTAgEAMBMGByq...your key content...
-----END PRIVATE KEY-----"
```

The service-account JSON and the `.p8` key go in the settings themselves, the whole file in one quoted value.

1. Create provider SKUs with provider `apple` and external ID equal to the App Store product ID.
2. Client validates StoreKit 2 purchases with `POST /api/v1/payments/validate/apple` using `signed_transaction_info`.
3. If only transaction ID is available, send `transaction_id` and server fetches App Store Server API transaction info.
4. Configure App Store Server Notifications v2 to `POST /api/v1/payments/webhooks/apple`.

Apple docs: [App Store Server API](https://developer.apple.com/documentation/appstoreserverapi),
[Get Transaction Info](https://developer.apple.com/documentation/appstoreserverapi/get-transaction-info),
[App Store Server Notifications](https://developer.apple.com/documentation/appstoreservernotifications).

### Steam MicroTxn

```bash
GAMEND_PAYMENTS_ENVIRONMENT=sandbox
GAMEND_PAYMENTS_STEAM_WEB_API_KEY=steam_web_api_key
GAMEND_PAYMENTS_STEAM_APP_ID=480
```

If `GAMEND_PAYMENTS_STEAM_WEB_API_KEY` is unset, payments reuse `GAMEND_OAUTH_STEAM_API_KEY` from Steam OpenID config.

1. Create provider SKUs with provider `steam` and external ID equal to the numeric Steam item ID.
2. Client starts payment with `POST /api/v1/payments/checkout/steam` using `steam_id`.
3. After Steam approval, client calls `POST /api/v1/payments/steam/finalize` with `order_id`.
4. Use Steam reports for later reconciliation of refunds and chargebacks.

Steam docs: [ISteamMicroTxn](https://partner.steamgames.com/doc/webapi/isteammicrotxn).

## Admin and hooks

Use Admin > Payments to view provider status and masked environment variables, products, provider SKUs, purchases, entitlements, webhook events, and reconciliation cursors.

Stripe purchases with a Checkout Session ID show a Reconcile Stripe action while pending, stuck, or completed. It retrieves the session from Stripe and fulfills paid sessions, cancels expired sessions, leaves open/processing sessions pending, or backfills subscription period metadata on completed subscriptions.

```text
after_purchase_fulfilled(purchase)
after_purchase_revoked(purchase)
after_entitlement_changed(entitlement)
before_entitlement_notice(entitlement, notice)
```

An entitlement can also be given with no purchase (a trial, a reward, support's goodwill): `Payments.grant_entitlement/3` (an `expires_at`, or none), `extend_entitlement/3` (days added to a granted row with an end, from now if it had ended or was revoked) and `revoke_entitlement/3`. A row a purchase made answers `{:error, :purchased}` to the last two: its purchase ends it, or the provider's next sync would undo the change.

`after_entitlement_changed` runs on every write of an entitlement, renewals included, so it is the wrong place to tell a player anything. A grant that should be announced asks for it: `notify: true` on `Payments.grant_entitlement/3` or `extend_entitlement/3`, or the Tell user box beside Add days on Admin > Payments. The notice goes through the player's choices for the "Payments" notification group (or a host group that `includes: ["payments"]`), and repeats collapse: one row per title and one email per subject an hour. `before_entitlement_notice` changes its words, link or group, or returns `{:error, reason}` to send nothing.

`after_purchase_revoked` runs once per purchase ending. One refund reaches the server as several events (`charge.refunded`, `refund.created`, `refund.updated`; a store notification and the client's revalidation), and only the one that ends the purchase runs it; the others are recorded in the purchase's `raw_provider_payload` and change nothing. A later event that ends it differently (a dispute's `revoked` becoming `refunded`) runs it again, with the new status. Deliveries of one webhook event take turns, so a retry arriving while the first is still running waits for it and is then answered as a duplicate.

The default hooks module (`Gamend.Hooks.Default`, used when `:hooks_module` names none) mirrors payment state into user metadata under payments; a game that sets its own hooks module and wants the mirror adds it with `config :gamend_core, :host_hook_modules` instead, or calls `Gamend.Hooks.Default`'s payment hooks from its own. Purchase IDs are tracked in payments.purchase_ids, entitlement keys in payments.entitlements, and entitlement IDs in payments.entitlement_ids. Subscription products use the same entitlement metadata and include expires_at in payments.entitlement_details.

Use these hooks for analytics, custom fulfillment, notifications, or external sync.

## Revenue

The Revenue card on Admin > Payments shows production money per currency (amounts never add across currencies): lifetime, this month, last month and the last 30 days, each as net (charged minus refunded) with its sales, renewals and refunds, a column per month for the last 12, and the totals by provider and by product. Months are UTC and count when the money moved.

It is read from `payment_charges`, one row each time money moved (`Gamend.Payments.Charges`):

| Row | Written when |
|---|---|
| `sale` | a purchase is first fulfilled, with the purchase's amount |
| `renewal` | Stripe charges a subscription again (`charge.succeeded`, traced to the subscription through its invoice; a renewal, or the first charge when a trial ends), Apple sends a renewal notification with a new transaction, or a Google subscription notification finds a new order id (at the plan's recurring price) |
| `refund` | a refund, a lost dispute or a store refund ends the purchase, and the unused part of a plan refunded on a plan change. A won dispute removes it again |

Each row is written once, however many times its webhook arrives. A Google renewal the client validates before its notification arrives is a purchase of its own and counts as a sale; the notification then finds that purchase holding the order id and records no renewal, so one order counts once. A Play subscription is at its plan's recurring price in the currency's minor unit (JPY 500 is 500, USD 4.99 is 499, KWD 1.250 is 1250). A partial refund made in the Stripe Dashboard ends nothing and is not counted, and an expiry is no refund. An App Store sale or renewal is at the price Apple's signed transaction says the buyer paid, in their storefront's currency, or the SKU's `unit_amount` when it names none. A row with no amount at all counts as a sale and adds nothing. Renewals Stripe charged before this table existed were written over their purchase and are not recovered; the migration fills a sale for every purchase already paid and a refund for every one already refunded. Amounts are what the buyer paid: tax included wherever the store or Stripe Checkout charged it on top, and before the store's commission or Stripe's fees, which this server never sees. Net only takes refunds off.

## Reference

- **HTTP API:** [/api/docs](/api/docs) - every endpoint, parameter and response, generated from the spec.
- **Elixir API:** [`Gamend.Payments`](https://docs.gamend.org/Gamend.Payments.html) - the functions a plugin calls, with their
  signatures and docs.
