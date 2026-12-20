# `Gamend.Idempotency.Status`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/idempotency/status.ex#L1)

Where a keyed call stands (`Gamend.Idempotency.Record`):

- `started` – claimed, and its action is running or the server stopped
  while it ran
- `finished` – answered, with the reply kept
- `lost` – it ended with no reply to give back: a server error, a timeout,
  or a reply too large to keep

# `t`

```elixir
@type t() :: String.t()
```

# `all`

```elixir
@spec all() :: [t()]
```

Every value.

# `finished`
*macro* 

# `lost`
*macro* 

# `started`
*macro* 

---

*Consult [api-reference.md](api-reference.md) for complete listing*
