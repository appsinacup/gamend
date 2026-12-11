# `Gamend.Payments.Providers.Google`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/payments/providers/google.ex#L1)

Google Play Billing adapter.

Validates one-time purchases and subscriptions through Android Publisher API.
Real-time developer notifications are decoded here and processed by
`Gamend.Payments`.

# `acknowledge`

Acknowledges a purchase the server granted, a one-time product or a
subscription: Play refunds one nobody acknowledged within three days, and a
client that crashed between the grant and its own acknowledgement would
lose it. Only after the grant (`Payments.validate_store_purchase/3` calls
this once the purchase is completed), so a purchase the server refused
stays unacknowledged and Play refunds it. A failure refuses nothing: the
purchase is granted, the client acknowledges as well, and a revalidation
(or, for a subscription, Play's next notification about it) tries again.
Logged.

# `config_status`

# `validate_purchase`

# `verify_webhook`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
