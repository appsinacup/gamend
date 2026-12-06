# `Gamend.Payments.ProviderId`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/payments/provider_id.ex#L1)

The payment providers core knows, as stored in `purchases.provider`.

# `t`

```elixir
@type t() :: String.t()
```

# `all`

```elixir
@spec all() :: [t()]
```

Every value.

# `apple`
*macro* 

# `google`
*macro* 

# `steam`
*macro* 

# `stores`

```elixir
@spec stores() :: [String.t()]
```

The app stores: each sets its own prices, so a row of theirs names no price
a client could pick for itself.

# `stripe`
*macro* 

---

*Consult [api-reference.md](api-reference.md) for complete listing*
