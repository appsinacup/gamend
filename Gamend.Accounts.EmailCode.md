# `Gamend.Accounts.EmailCode`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/email_code.ex#L1)

The owner's approval of a change to how their account signs in: six digits
emailed to the address it has now.

A session or an access token says someone signed in once, and a password
says someone knows it. Neither is the owner, and each was enough to put a new
way in on the account (another email, a password, a provider, a device id, a
personal API token), which then outlives the session it was made from. With
`auth.require_email_verification` on, each of those also takes a code from
the current inbox.

Every way in a player can add asks here, through `verify/2`, before it
writes. A server's own code (a plugin, an admin task) calls the writes
themselves and is not asked.

Only a confirmed address is asked. One nobody proved may be a typo, and its
code would go to a stranger; an account with no address has no inbox to ask.

# `check`

```elixir
@spec check(Gamend.Accounts.User.t(), String.t() | nil) ::
  :ok | {:error, :email_code_required | :wrong_code | {:locked, pos_integer()}}
```

`verify/2` without spending the code, for a page that hands it on to the
request that does. A wrong one counts all the same.

# `confirmed_email?`

```elixir
@spec confirmed_email?(Gamend.Accounts.User.t()) :: boolean()
```

Whether `user` has an address somebody proved to read.

# `pending?`

```elixir
@spec pending?(Gamend.Accounts.User.t()) :: boolean()
```

Whether a code emailed to `user`'s address has neither been spent nor expired.

# `request`

```elixir
@spec request(Gamend.Accounts.User.t(), module()) ::
  :ok | {:error, :email_not_confirmed | {:locked, pos_integer()}}
```

Emails `user` a code, replacing the one before it.

- `:ok` also within a minute of the last one, when nothing more is sent and
  that one still works, so a stolen session cannot fill the inbox.
- `{:error, :email_not_confirmed}` for an account with no confirmed address.
- `{:error, {:locked, seconds}}` while the address is locked by failures.

# `required?`

```elixir
@spec required?(Gamend.Accounts.User.t()) :: boolean()
```

Whether a change to how `user` signs in takes an emailed code.

# `verify`

```elixir
@spec verify(Gamend.Accounts.User.t(), String.t() | nil) ::
  :ok | {:error, :email_code_required | :wrong_code | {:locked, pos_integer()}}
```

Spends the code `request/2` emailed. `:ok` at once, whatever the code, when
`required?/1` says none is needed.

- `{:error, :email_code_required}` with no code.
- `{:error, :wrong_code}` for a wrong, spent or expired one.
- `{:error, {:locked, seconds}}`: a wrong code counts toward the address's
  sign-in lockout (`Gamend.Accounts.LoginLockouts`), and the failure that
  locks it voids the code. With the lockout off, every wrong code voids it,
  so a guess always costs an email, which go out one a minute.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
