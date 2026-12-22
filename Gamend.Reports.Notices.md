# `Gamend.Reports.Notices`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/reports/notices.ex#L1)

The notifications reports send: one standing "N reports waiting" alert per
admin, a warning to a reported player, and a reply to a reporter who had an
account. `Gamend.Chat.Moderation.Notices` sends its own through `deliver/4`
and `alert_admins/2`.

The notification table
upserts on `(sender_id, recipient_id, title)` and each notice is sent with
the recipient as its own sender, so an admin keeps one alert whose count
moves rather than one per report, and a reporter one "reviewed" entry.

# `admin_title`

```elixir
@spec admin_title() :: String.t()
```

Title of the admin alert (constant, so alerts collapse into one).

# `alert_admins`

```elixir
@spec alert_admins(non_neg_integer(), %{
  title: String.t(),
  noun: String.t(),
  type: String.t(),
  url: String.t()
}) :: :ok
```

Tell every admin that `open_count` of a queue's reports wait, under its
`title`; `noun` is what the queue holds, in the singular.

# `default_reporter_message`

```elixir
@spec default_reporter_message(String.t(), String.t() | nil) :: String.t()
```

A starting point for the reply, by the status the report was closed with.
A fixed one ends on what the host pays for it (`Gamend.Reports.reward_text/1`).

# `default_warning_message`

```elixir
@spec default_warning_message() :: String.t()
```

A starting point for the warning. It never says who reported them.

# `deliver`

```elixir
@spec deliver(Ecto.UUID.t(), String.t(), String.t(), map()) :: :ok
```

Send one notice, the recipient as its own sender (see the module doc).
Best-effort, but never silent: an undelivered notice is a bug (an
unregistered `metadata["type"]` is rejected at write time), so it is logged.

# `notify_admins`

```elixir
@spec notify_admins(non_neg_integer()) :: :ok
```

Tell every admin how many reports are open, with a link to the queue
(`"url"`, which `/notifications` and a push open). Nothing is sent at zero:
an emptied queue leaves the last alert as it was, read or not.

# `notify_reporter`

```elixir
@spec notify_reporter(Ecto.UUID.t(), String.t(), String.t()) :: :ok
```

Send `message` to the player who filed a report, under `title` (core's
"Your report was reviewed", or the kind's: `Gamend.Reports.reply_title/1`).

# `reporter_title`

```elixir
@spec reporter_title() :: String.t()
```

Title of the reply a reporter receives.

# `warn_player`

```elixir
@spec warn_player(Ecto.UUID.t(), String.t()) :: :ok
```

Warn a reported player, from either queue.

# `warning_title`

```elixir
@spec warning_title() :: String.t()
```

Title of the warning a reported player receives.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
