# `Gamend.Chat.Moderation.Notices`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/chat/moderation/notices.ex#L1)

The notifications chat moderation sends: alerting admins that a report landed,
telling a player they were muted, and telling a reporter what came of their
report. They go out through `Gamend.Reports.Notices`, which also has the
warning to a player and the default reply to a reporter.

Every message has a `default_*` function so the admin console can prefill the
box and let a moderator edit it before sending. The text is the moderator's,
not core's — these are only sensible starting points.

All of them are sent with the recipient as their own sender: the notification
table upserts on `(sender_id, recipient_id, title)`, so a
player who is muted twice keeps one "You have been muted" entry (re-marked
unread) instead of collecting a pile, and an admin sees one standing "New
chat reports" alert rather than one per report.

# `default_mute_message`

```elixir
@spec default_mute_message(Gamend.Bans.Ban.t()) :: String.t()
```

Default body for the notice a muted player receives.

# `default_warning_message`

```elixir
@spec default_warning_message(String.t() | nil) :: String.t()
```

Default body for a moderator warning about a reported message.

# `mute_title`

```elixir
@spec mute_title() :: String.t()
```

Title used for the player mute notice.

# `notify_admins_of_report`

```elixir
@spec notify_admins_of_report(non_neg_integer()) :: :ok
```

Tell every admin that a report is waiting.

Best-effort and fire-and-forget: a failure here must never take down the
report that triggered it.

# `notify_muted`

```elixir
@spec notify_muted(Ecto.UUID.t(), String.t()) :: :ok
```

Send `message` to a muted player.

# `notify_reporter`

```elixir
@spec notify_reporter(Ecto.UUID.t(), String.t()) :: :ok
```

Tell a reporter what came of their report.

# `report_resolved_title`

```elixir
@spec report_resolved_title() :: String.t()
```

Title used when telling a reporter their report was handled.

# `report_title`

```elixir
@spec report_title() :: String.t()
```

Title used for the admin report alert (constant, so alerts collapse).

---

*Consult [api-reference.md](api-reference.md) for complete listing*
