# `Gamend.Payments.Providers.Google`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/payments/providers/google.ex#L1)

Google Play Billing adapter.

Validates one-time purchases and subscriptions through Android Publisher API.
Real-time developer notifications are decoded here and processed by
`Gamend.Payments`.

# `acknowledge`

Acknowledges a subscription the server granted, as a one-time product is
when it is validated: Play refunds one nobody acknowledged within three
days, and a client that crashed between the grant and its own
acknowledgement would lose it. Only after the grant, so a purchase the
server refused stays unacknowledged and is refunded. A failure refuses
nothing: the purchase is granted, the client acknowledges as well, and
Play's next notification about it tries again. Logged.

# `config_status`

# `validate_purchase`

# `verify_webhook`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
