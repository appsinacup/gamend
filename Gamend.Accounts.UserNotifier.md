# `Gamend.Accounts.UserNotifier`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/user_notifier.ex#L1)

Every email core sends: the account's (confirmation, magic link, email
change, codes, deletion warning) and the notifications a user chose to get
by email. Each is a `Gamend.Mail.Message`, sent as plain text and, with the
website there, as HTML in the site's one look (`GamendWeb.MailLayout`).
Each send, and each failure, is recorded for the admin (`Gamend.Sent`),
with its sign-in links and codes hidden.

# `deliver_account_activated`

Deliver a notification that the user's account has been activated by an admin.
Silently returns `{:ok, :no_email}` if the user has no email address.

# `deliver_confirmation_instructions`

Deliver the email that confirms an account: a link, and with `code` the
same confirmation as six digits to type into the game. A magic link sent to
an account not yet confirmed comes here too, with no code.

# `deliver_inactivity_warning`

Warn a user that their account will be deleted after `days` of inactivity.

Sent by `Gamend.Accounts.InactivityNotifier` ahead of the retention
sweep; signing in resets the clock, so the action the mail asks for is just
"log in".

# `deliver_login_code`

Deliver the six digits that log in, typed on the site's log-in page or in
a game; with `url`, a magic link beside them.

# `deliver_login_instructions`

Deliver instructions to log in with a magic link.

# `deliver_notification`

A notification the user chose to get by email
(`Gamend.Notifications.notify/3`). `unsubscribe_url` is in the footer and
in the `List-Unsubscribe` headers too (RFC 8058 one-click), so a mail
client's own "Unsubscribe" button works without opening the site.

# `deliver_reset_code`

Deliver the six digits a game asks for to set a new password: a password
forgotten, on a client with no page to open a link in.

# `deliver_test_email`

Send a simple test email to the given recipient address. Used by admin tools
to verify SMTP configuration and delivery.
Returns the same shape as `deliver/3`.

# `deliver_update_email_instructions`

Deliver instructions to update a user email: the link, and with `code` the
six digits a game takes instead (`Gamend.Accounts.request_user_email_change/4`).

# `deliver_verify_code`

Deliver the six digits that approve a change to how the account signs in
(`Gamend.Accounts.EmailCode`). It goes to the address the account has now,
so it also tells the owner that someone signed in is asking.

# `job_result`

```elixir
@spec job_result({:ok, term()} | {:error, term()}) ::
  :ok | {:cancel, term()} | {:error, term()}
```

What an Oban job returns for a send's result: `:ok`, `{:cancel, reason}`
when the mail service refused the message for good (a 5xx reply, such as an
address that does not exist), which a retry only repeats, else
`{:error, reason}`, which Oban retries.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
