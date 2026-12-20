# `Gamend.Idempotency.Record`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/idempotency/record.ex#L1)

One call a client sent with an idempotency key.

Fields:

- `user_id` – the caller. A key is its caller's own
- `key_hash` – SHA-256 of the caller, the scope and the client's key; the
  lookup key, unique per caller
- `scope` – what was called (`POST /api/v1/lobbies`, `hook:shop.buy`), cut
  to 255 characters, for whoever reads the table
- `fingerprint` – SHA-256 of the request, so a key sent again with another
  request is refused
- `status` – `Gamend.Idempotency.Status`
- `reply` – the reply as an Erlang term, once `finished`

See `Gamend.Idempotency`.

# `t`

```elixir
@type t() :: %Gamend.Idempotency.Record{
  __meta__: term(),
  fingerprint: binary() | nil,
  id: String.t() | nil,
  inserted_at: DateTime.t() | nil,
  key_hash: binary() | nil,
  reply: binary() | nil,
  scope: String.t() | nil,
  status: String.t() | nil,
  updated_at: DateTime.t() | nil,
  user_id: String.t() | nil
}
```

A keyed call and, once it finished, its reply.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
