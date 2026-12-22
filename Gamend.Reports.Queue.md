# `Gamend.Reports.Queue`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/reports/queue.ex#L1)

What the two report queues do alike: closing a report once however many
moderators press at the same time, and counting them.

`Gamend.Reports` (pages, words, players) and `Gamend.Chat.Reports` (chat
messages) keep their own tables, statuses and hooks. Both rows have
`status`, `resolution_note`, `resolved_by` and `resolved_at`, and a
`resolve_changeset/2`, which is all this needs.

# `count_by_status`

```elixir
@spec count_by_status(module()) :: %{required(String.t()) =&gt; non_neg_integer()}
```

Reports per status, as `%{status => count}`.

# `count_today`

```elixir
@spec count_today(Ecto.Queryable.t()) :: non_neg_integer()
```

How many of `query`'s reports were filed in the last 24 hours. Counted on rows, so it holds across restarts and instances.

# `move`

```elixir
@spec move(struct(), String.t(), map(), [String.t()]) ::
  {:ok, struct()} | {:error, Ecto.Changeset.t() | :status_changed}
```

Move `report` to `status`, one of `allowed`, noting who closed it and when
(`"note"` and `"resolved_by"` in `attrs`, string keys). Back to an
unresolved status, those are cleared.

Written only while the report still has the status `report` holds, else
`{:error, :status_changed}`. What a close sends (a hook, a message to the
reporter) follows from that status, and deciding it from the caller's struct
let two moderators closing one open report both see it open: both writes
landed and everything was sent twice. Now the second writes nothing.

# `over?`

```elixir
@spec over?(integer() | nil, non_neg_integer()) :: boolean()
```

Whether `count` has reached `limit`; 0 or nil is no limit.

# `reply`

```elixir
@spec reply(map()) :: String.t() | nil
```

The reply for the reporter in `attrs` (`"message"`), nil when there is nothing to send.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
