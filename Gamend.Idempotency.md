# `Gamend.Idempotency`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/idempotency.ex#L1)

A call a client may send again without it running twice.

A client that lost the reply to a call cannot tell whether the call took
effect. It sends the call again with the same *idempotency key*, a string of
its own making, and gets the first call's reply back: the action runs once.

A key belongs to its caller and to what was called (the `scope`), so two
players, or two endpoints, never meet on one key. What a key answers:

| The key is | Answer |
|---|---|
| new | the action runs, and its reply is kept |
| finished | the kept reply; nothing runs |
| still running | `{:error, :idempotency_in_progress}` |
| sent before with another request | `{:error, :idempotency_key_reused}` |
| ended with no reply kept | `{:error, :idempotency_outcome_unknown}` |
| not 1 to 255 printable characters | `{:error, :idempotency_key_invalid}` |

A key never runs its action a second time. A call that ended in a server
error or a timeout, whose server stopped while it ran, or whose reply was
larger than `max_idempotent_reply_size`, has no reply to give back, and
running it again could apply it twice: its key answers
`idempotency_outcome_unknown` from then on, and the client reads the state
it meant to change. A key is forgotten after
`GAMEND_RETENTION_IDEMPOTENCY_KEYS_HOURS` (`Gamend.Retention`).

## Where it runs

Core calls this for every transport: the `Idempotency-Key` header of a
signed-in API request (`GamendWeb.Plugs.Idempotency`), and the
`idempotency_key` of a `call_hook` over HTTP, the socket or WebRTC
(`Gamend.Hooks.HookSchemas`). A host calls `run/5` for a path of its own
that neither covers, such as a LiveView event:

    Gamend.Idempotency.run(user.id, "shop:buy", key, params, fn _claim ->
      Shop.buy(user, params)
    end)

Call it outside a transaction: the claim has to be committed before the
action runs, for a second request to see it.

## The rule is the write

The claim is an insert under a unique index on the caller and the key, so
of two requests that arrive together one inserts and runs, and the other
reads the row and answers `idempotency_in_progress`.

# `claim`

```elixir
@type claim() :: %{id: String.t(), token: String.t()}
```

A claimed key, for `finish/2`, `release/1` and `lose/1`. `token` is unique
to the caller, the scope and the key together: a string safe to build
another key from, such as a ledger's (`Gamend.Hooks.idempotency_key/0`).

# `outcome`

```elixir
@type outcome() :: :keep | :release | :lose
```

What becomes of a claimed key once its action answered.

# `refusal`

```elixir
@type refusal() ::
  :idempotency_key_invalid
  | :idempotency_key_reused
  | :idempotency_in_progress
  | :idempotency_outcome_unknown
  | :user_not_found
```

Why a key did not run its action.

# `claim`

```elixir
@spec claim(String.t(), String.t(), term(), term()) ::
  {:ok, claim()} | {:replay, term()} | {:error, refusal()}
```

Claims `key` for one run of what `scope` names.

`{:ok, claim}` means the caller runs the action and then says how it ended:
`finish/2`, `release/1` or `lose/1`. `{:replay, reply}` is the reply an
earlier call finished with. `run/6` does all of it around a function; a
caller that cannot wrap its action, as a plug cannot wrap a controller,
calls these.

# `finish`

```elixir
@spec finish(claim(), term()) :: :ok
```

Keeps `reply` as the claimed key's answer. A reply larger than
`max_idempotent_reply_size` is not kept: the key is lost, and says so in
the log.

# `lose`

```elixir
@spec lose(claim()) :: :ok
```

Marks the claimed key as ended with no reply to give back.

# `older_than_query`

```elixir
@spec older_than_query(pos_integer()) :: Ecto.Query.t()
```

Keys claimed more than `hours` ago. For `Gamend.Retention`.

# `release`

```elixir
@spec release(claim()) :: :ok
```

Forgets the claimed key: nothing ran, so the same key may run again.

# `run`

```elixir
@spec run(String.t(), String.t(), term(), term(), (claim() -&gt; result), (result -&gt;
                                                                    outcome())) ::
  result | {:error, refusal()}
when result: term()
```

Runs `fun` once for `key`, and answers what it answered, now or on any
later call with the same key and `request`.

`request` is any term that says what was asked (the arguments, the body): a
key sent again with another one is refused. `fun` takes the claim. `settle`
reads `fun`'s answer and says what becomes of the key: `:keep` the answer
for a retry (the default, whatever the answer), `:release` the key because
nothing ran, so a retry runs again, or `:lose` it because what ran is
unknown.

If `fun` raises, the key is lost and the exception goes on.

# `valid_key?`

```elixir
@spec valid_key?(term()) :: boolean()
```

Whether `key` can be an idempotency key: 1 to 255 bytes of printable text.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
