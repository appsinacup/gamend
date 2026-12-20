# `Gamend.Accounts.ChangeApproval`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/change_approval.ex#L1)

What the website asks before an account's ways to sign in change, or the
account is deleted: a session may be one left open on someone else's desk,
and a remembered one is weeks old.

One proof, the first the account can give:

- the code emailed to its current address (`Gamend.Accounts.EmailCode`),
  where the server asks for one. It stands in for a recent sign-in, since
  signing in by an emailed link proves the same inbox;
- a recent sign-in (`Gamend.Accounts.sudo_mode?/1`);
- nothing from a guest (`User.anonymous?/1`), who has neither an address nor
  a way to sign in again.

The API asks for the code alone (`EmailCode.verify/2`): a token says nothing
about when its owner signed in.

# `refusal`

```elixir
@type refusal() ::
  :recent_sign_in_required
  | :email_code_required
  | :wrong_code
  | {:locked, pos_integer()}
```

# `approve`

```elixir
@spec approve(Gamend.Accounts.User.t(), String.t() | nil) :: :ok | {:error, refusal()}
```

Whether `user`, as `Gamend.Accounts.Scope.user/1` resolves them (it carries
when they signed in), may make the change. Spends the code it takes one of.

# `check`

```elixir
@spec check(Gamend.Accounts.User.t(), String.t() | nil) :: :ok | {:error, refusal()}
```

`approve/2` without spending the code, for a page that posts it on.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
