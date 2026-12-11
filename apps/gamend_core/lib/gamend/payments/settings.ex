defmodule Gamend.Payments.Settings do
  @moduledoc """
  Store credentials, per provider.

  `environment` is the global switch between sandbox and real money; each
  provider's keys are selected from it, so a sandbox key in production (or the
  reverse) is a configuration error rather than a silent test transaction.

  These are namespaced away from `Gamend.OAuth.Providers` deliberately:
  Apple issues *different* keys for Sign in with Apple and the App Store Server
  API, from different portals, and the two must not share one name.
  """

  use Gamend.Settings.Provider,
    app: :gamend_core,
    group: :payments,
    label: "Payments"

  setting(:environment, :atom,
    values: [:production, :sandbox],
    default: :production,
    doc: "sandbox while validating, production for real transactions."
  )

  # ── Stripe ──────────────────────────────────────────────
  # No API version setting: it is pinned in `ProviderConfig`, because the code
  # reads one version's shapes.

  setting(:stripe_sandbox_secret_key, :string,
    secret: true,
    doc: "sk_test_... key, used when environment is sandbox."
  )

  setting(:stripe_sandbox_webhook_secret, :string, secret: true)

  setting(:stripe_production_secret_key, :string,
    secret: true,
    required: :warn,
    when: {[:payments, :environment], :production},
    doc: "sk_live_... key, used when environment is production."
  )

  setting(:stripe_production_webhook_secret, :string, secret: true)

  setting(:stripe_managed_payments, :boolean,
    default: false,
    doc:
      "Sell through Stripe Managed Payments (Stripe is merchant of record: it charges and remits the buyer's VAT). Accept the terms and set a tax code on every product in the Stripe Dashboard first."
  )

  setting(:sandbox_accounts, :list,
    default: [],
    doc:
      "Emails of accounts whose store test purchases grant on a production server: Apple's sandbox and TestFlight, Google's license testers. Name the demo account App Review signs in with and your own testers. Everyone else's test purchase is kept as failed and grants nothing."
  )

  setting(:refund_window_days, :integer,
    default: 14,
    doc:
      "Days after paying in which a buyer can refund a Stripe purchase themselves (account settings, Payments): a one-off payment, or a subscription's last payment with the subscription cancelled now. 0 turns it off. Admins can refund any Stripe purchase at any time."
  )

  setting(:self_refunds_per_account, :integer,
    default: 1,
    doc:
      "How many refunds a buyer can make themselves (account settings, Payments) over the account's life, so buy, use and refund cannot repeat. 0 for no limit. Admins are not limited."
  )

  setting(:stripe_past_due_grace_days, :integer,
    default: 7,
    doc:
      "Days a Stripe subscription whose renewal failed (`past_due`) keeps its entitlement past the period it paid for, while Stripe retries the card. An `unpaid`, `incomplete` or `paused` one keeps none: the entitlement ends where the payments did. Set Stripe's failed-payment setting to cancel the subscription when the retries run out."
  )

  # ── Google Play ─────────────────────────────────────────
  @play [:google_play_package_name, :google_play_service_account_json]

  setting(:google_play_package_name, :string,
    required: :warn,
    with: @play
  )

  setting(:google_play_service_account_json, :string,
    secret: true,
    required: :warn,
    with: @play,
    doc: "The service-account JSON."
  )

  setting(:google_play_access_token, :string, secret: true)

  setting(:google_play_rtdn_token, :string,
    secret: true,
    doc:
      "Shared bearer token on the Pub/Sub push webhook. Without it the RTDN endpoint fails closed in production."
  )

  setting(:google_play_auto_acknowledge, :boolean,
    default: false,
    doc:
      "Acknowledge Play purchases for the client once the server grants them (one-time products and subscriptions), so one whose app crashed before its own acknowledgement is not refunded by Play after three days. One the server refuses stays unacknowledged, and Play refunds it."
  )

  # ── Apple App Store Server API ──────────────────────────
  @app_store [:apple_bundle_id, :apple_issuer_id, :apple_key_id]

  setting(:apple_bundle_id, :string,
    required: :warn,
    with: @app_store
  )

  setting(:apple_issuer_id, :string,
    secret: true,
    required: :warn,
    with: @app_store,
    doc: "Issuer id from App Store Connect -> Users and Access -> Integrations."
  )

  setting(:apple_key_id, :string,
    required: :warn,
    with: @app_store,
    doc: "Key id of the App Store Connect API key — not the Sign in with Apple key."
  )

  setting(:apple_private_key, :string,
    secret: true,
    doc: "Contents of the App Store Connect API key's .p8."
  )

  # ── Steam MicroTxn ──────────────────────────────────────
  setting(:steam_web_api_key, :string,
    secret: true,
    doc: "Falls back to the OAuth Steam key when unset."
  )

  setting(:steam_app_id, :string)

  # Overridable endpoints, so tests and sandboxes can point at a local stub.
  setting(:apple_app_store_server_base_url, :string)
  setting(:google_play_publisher_base_url, :string)
  setting(:steam_microtxn_base_url, :string)
end
