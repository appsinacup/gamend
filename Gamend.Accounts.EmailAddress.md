# `Gamend.Accounts.EmailAddress`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/email_address.ex#L1)

The shape an email address must have, in one place for every changeset that
takes one (sign-up, an email change, a provider's sign-in, a report).

The address is plain ASCII as mail services take it:

  * before the `@`, letters, digits and `_ ' + -`, in runs joined by single
    dots (no dot first, last or twice in a row);
  * after it, a domain with at least one dot: labels of letters, digits and
    inner hyphens, ending on a top-level domain of two or more letters.

`ana@gmail`, `ana@gmail.com.`, `ana..b@gmail.com` and `<ana@gmail.com>` are
refused here. A looser shape let them through, and the mail service then
refused them at send time (`550 Invalid recipient address`), so the player
was told to check an inbox that got nothing.

# `validate`

```elixir
@spec validate(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
```

Refuses a `field` that is not an address mail can be sent to.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
