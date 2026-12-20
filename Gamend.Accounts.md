# `Gamend.Accounts`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts.ex#L1)

The Accounts context.

## Usage

    # Lookup by id or email
    user = Gamend.Accounts.get_user(123)
    user = Gamend.Accounts.get_user_by_email("me@example.com")

    # Update a user
    {:ok, user} = Gamend.Accounts.update_user(user, %{display_name: "NewName"})

    # Search (paginated) and count
    users = Gamend.Accounts.search_users("bob", page: 1, page_size: 25)
    count = Gamend.Accounts.count_search_users("bob")

# `password_error`

```elixir
@type password_error() ::
  :invalid_credentials | :email_not_confirmed | {:locked, pos_integer()}
```

Why `authenticate_by_password/2` signed nobody in.

# `approve_account_change`

# `attach_device_to_user`

# `authenticate_by_password`

```elixir
@spec authenticate_by_password(String.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, password_error()}
```

Checks an email and password, counting failures per address
(`Gamend.Accounts.LoginLockouts`).

`{:error, {:locked, seconds}}` when the address is locked, before the
password is looked at, and for the failure that locks it.

`{:error, :email_not_confirmed}` for the right password on an account whose
email was never confirmed: registering takes no password, so only a guest
account given an email, or one registered when the API still took one, can
have it. The password signs nobody in until the inbox's owner has confirmed
it. It is answered only after the password matched, so it tells nothing to
someone who does not know it.

# `avatar_key`

# `broadcast_friend_update`

# `broadcast_member_update`

# `broadcast_user_update`

# `cache_user`

```elixir
@spec cache_user(Gamend.Accounts.User.t()) :: Gamend.Accounts.User.t()
```

Stores `user` under the canonical user cache key (with the standard TTL).

Call after writes that update the user row outside this module (e.g. lobby
or party membership) so subsequent `get_user/1` reads stay warm and
consistent instead of serving the pre-write struct until the TTL expires.

# `can_upload_avatar?`

```elixir
@spec can_upload_avatar?(Gamend.Accounts.User.t()) :: boolean()
```

Whether `user` may upload an avatar, per `anonymous_can_upload_avatar`.

# `cancel_deletion`

```elixir
@spec cancel_deletion(Gamend.Accounts.User.t()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t()}
```

Keep an account that was scheduled for deletion. A no-op for one that was not.

# `change_user_display_name`

# `change_user_email`

```elixir
@spec change_user_email(Gamend.Accounts.User.t(), map(), keyword()) ::
  Ecto.Changeset.t()
```

Returns an `%Ecto.Changeset{}` for changing the user email.

See `Gamend.Accounts.User.email_changeset/3` for a list of supported options.

## Examples

    iex> change_user_email(user)
    %Ecto.Changeset{data: %User{}}

# `change_user_password`

```elixir
@spec change_user_password(Gamend.Accounts.User.t(), map(), keyword()) ::
  Ecto.Changeset.t()
```

Returns an `%Ecto.Changeset{}` for changing the user password.

See `Gamend.Accounts.User.password_changeset/3` for a list of supported options.

## Examples

    iex> change_user_password(user)
    %Ecto.Changeset{data: %User{}}

# `change_user_registration`

# `change_user_registration_for_validation`

# `change_username`

# `check_account_change`

# `confirm_user`

# `confirm_user_by_code`

# `confirm_user_by_token`

# `count_admins`

# `count_list_all_users`

# `count_search_users`

# `count_unactivated_users`

# `count_user_tokens`

# `count_users`

# `count_users_in_lobbies`

# `count_users_in_parties`

# `count_users_online`

# `count_users_with_password`

# `count_users_with_provider`

# `delete_user`

```elixir
@spec delete_user(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, :not_found | Ecto.Changeset.t()}
```

Deletes a user and associated resources.

`by` says who or what asked (a `Gamend.Accounts.DeletedBy`), counted as the
`by` of the `accounts.deleted` event once the row is gone. It has no user
id, so it is a count and never a row: nothing kept names the account.

Returns `{:ok, user}` on success, `{:error, :not_found}` when the user was
deleted first, or `{:error, changeset}` on failure.

# `delete_user_storage`

# `deletion_grace_days`

```elixir
@spec deletion_grace_days() :: non_neg_integer()
```

Days a player's own deletion waits (`auth.deletion_grace_days`); 0 deletes at once.

# `deletion_scheduled?`

```elixir
@spec deletion_scheduled?(Gamend.Accounts.User.t() | nil) :: boolean()
```

Whether `user` is waiting out a deletion grace period.

# `deliver_login_instructions`

# `deliver_user_confirmation_instructions`

# `deliver_user_update_email_instructions`

# `device_auth_enabled?`

```elixir
@spec device_auth_enabled?() :: boolean()
```

Whether device-based auth is enabled. Defaults to on.

# `display_label`

```elixir
@spec display_label(Gamend.Accounts.User.t() | Ecto.UUID.t() | nil) :: String.t()
```

How to name a user in text a PLAYER reads: `"Ana (drift-2378)"`, or just the
username when there is no display name. Mirrors the client's
`UserDisplayUtil.name_with_username`, so a notification and the friends list
it sends you to name the same person the same way.

Never falls back to the id. Every account has a server-assigned username, and
`"User #0198f7be-…"` reads like a name while telling the reader nothing.

# `display_name`

```elixir
@spec display_name(Gamend.Accounts.User.t() | Ecto.UUID.t() | nil) :: String.t()
```

The short form of `display_label/1`: the display name, or the username when
there is none. No parenthesised handle.

Use this where the name sits inside a sentence the player reads — "Ana
invited you" — and `display_label/1` where it stands on its own and the
handle disambiguates, such as an admin table or a friends list.

This exists because the fallback was being written inline, differently, in
four places: parties sent `display_name || ""`, so an invite from a player
who had set no display name arrived from nobody; group invites wrote
`display_name || username`; three admin views fell through to the email and
then the raw id, which `display_label/1` documents as the thing not to do.

# `drop_email_taken`

# `due_deletions_query`

```elixir
@spec due_deletions_query() :: Ecto.Query.t()
```

Accounts whose deletion date has passed. For `Gamend.Retention`.

# `email_code_required?`

# `email_taken?`

# `end_sign_in`

# `find_or_create_from_apple`

# `find_or_create_from_device`

# `find_or_create_from_discord`

# `find_or_create_from_facebook`

# `find_or_create_from_github`

# `find_or_create_from_google`

# `find_or_create_from_steam`

# `generate_user_session_token`

# `get_linked_providers`

```elixir
@spec get_linked_providers(Gamend.Accounts.User.t()) :: %{
  google: boolean(),
  facebook: boolean(),
  github: boolean(),
  discord: boolean(),
  apple: boolean(),
  steam: boolean(),
  device: boolean()
}
```

Returns a map of linked OAuth providers for the user.

Each provider is a boolean indicating whether that provider is linked.

# `get_user`

```elixir
@spec get_user(Ecto.UUID.t()) :: Gamend.Accounts.User.t() | nil
```

Gets a single user by ID.

Returns `nil` if the User does not exist.

## Examples

    iex> get_user(123)
    %User{}

    iex> get_user(Ecto.UUID.generate())
    nil

# `get_user!`

```elixir
@spec get_user!(Ecto.UUID.t()) :: Gamend.Accounts.User.t()
```

Gets a single user.

Raises `Ecto.NoResultsError` if the User does not exist.

## Examples

    iex> get_user!(123)
    %User{}

    iex> get_user!(456)
    ** (Ecto.NoResultsError)

# `get_user_by_apple_id`

```elixir
@spec get_user_by_apple_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their Apple ID.

Returns `%User{}` or `nil`.

# `get_user_by_confirm_token`

# `get_user_by_discord_id`

```elixir
@spec get_user_by_discord_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their Discord ID.

Returns `%User{}` or `nil`.

# `get_user_by_email`

```elixir
@spec get_user_by_email(String.t()) :: Gamend.Accounts.User.t() | nil
```

Gets a user by email.

## Examples

    iex> get_user_by_email("foo@example.com")
    %User{}

    iex> get_user_by_email("unknown@example.com")
    nil

# `get_user_by_email_and_password`

```elixir
@spec get_user_by_email_and_password(String.t(), String.t()) ::
  Gamend.Accounts.User.t() | nil
```

Gets a user by email and password. `nil` for a wrong password, for an
address locked by too many failures, and for an email not yet confirmed
(`authenticate_by_password/2` says which).

## Examples

    iex> get_user_by_email_and_password("foo@example.com", "correct_password")
    %User{}

    iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
    nil

# `get_user_by_facebook_id`

```elixir
@spec get_user_by_facebook_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their Facebook ID.

Returns `%User{}` or `nil`.

# `get_user_by_github_id`

```elixir
@spec get_user_by_github_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their GitHub ID.

Returns `%User{}` or `nil`.

# `get_user_by_google_id`

```elixir
@spec get_user_by_google_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their Google ID.

Returns `%User{}` or `nil`.

# `get_user_by_magic_link_token`

# `get_user_by_session_token`

# `get_user_by_steam_id`

```elixir
@spec get_user_by_steam_id(String.t()) :: Gamend.Accounts.User.t() | nil
```

Get a user by their Steam ID (steam_id).

Returns `%User{}` or `nil`.

# `get_user_by_username`

```elixir
@spec get_user_by_username(String.t()) :: Gamend.Accounts.User.t() | nil
```

Gets a user by their unique username handle (case-insensitive; usernames
are stored lowercase).

# `has_password?`

```elixir
@spec has_password?(Gamend.Accounts.User.t()) :: boolean()
```

Returns whether the user has a password set.

# `invalidate_user_cache_by_id`

```elixir
@spec invalidate_user_cache_by_id(Ecto.UUID.t()) :: :ok
```

Public cache invalidation for cross-module use (lobbies, parties, groups).
Accepts a user ID and clears both the primary and all index caches.

# `link_account`

# `link_device_id`

# `list_admin_ids`

# `list_all_users`

# `list_user_tokens`

# `login_user_by_code`

# `login_user_by_magic_link`

# `merge_metadata`

# `notify_existing_account`

# `pick_avatar_icon`

# `pick_avatar_picture`

# `player_stats`

# `prune_user_avatars`

# `refresh_account_class`

# `register_unconfirmed_user_and_deliver`

# `register_user`

# `register_user_and_deliver`

# `request_deletion`

```elixir
@spec request_deletion(Gamend.Accounts.User.t(), String.t() | nil) ::
  {:ok, :deleted}
  | {:ok,
     {:scheduled, Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
  | {:error, :not_found | Ecto.Changeset.t()}
```

A player deleting their own account, with the `reason` they picked (a
`Gamend.Accounts.DeletionReason`, or nil when they picked none).

Counted as `accounts.deletion_requested` (its `reason` dimension) whatever
happens next: a request the player later cancels by signing in still
counts, since the reason is what they said when they asked.

With `auth.deletion_grace_days` at 0 the account is deleted now, by
`delete_user/2`. Otherwise it is scheduled that many days out and signed out
everywhere (every session, access, refresh and personal API token), and
`Gamend.Retention` deletes it on the day unless its owner signs in on the
website first (`cancel_deletion/1`). An account already scheduled keeps its
date. The expired session tokens come back so the caller can disconnect
their LiveViews. `{:error, :not_found}` when another delete took the
account first.

Admin deletions and the retention sweeps call `delete_user/2` and never wait.

# `request_email_code`

# `request_login_code`

# `request_password_reset`

# `request_user_email_change`

```elixir
@spec request_user_email_change(
  Gamend.Accounts.User.t(),
  map(),
  (String.t() -&gt; String.t()),
  module()
) ::
  :ok | {:error, Ecto.Changeset.t()}
```

An email change a game client asks for (`POST /api/v1/me/email`), as the
settings page's Save asks for one: the new address is emailed the page's
link and six digits `update_user_email_by_code/2` takes, and nothing
changes until one of them comes back. A guest adds its first address the
same way.

- `:ok` when the email went, and when the address belongs to another
  account, which gets nothing: refusing would tell any account which
  addresses have one, as the page's answer does not.
- `:ok` and no email within a minute of the last one asked for, so a
  client cannot turn the call into a way to mail any address over and
  over; the code already sent still works.
- `{:error, changeset}` for an address the account would refuse, or the
  one it has.

# `require_account_activation?`

```elixir
@spec require_account_activation?() :: boolean()
```

Whether new accounts require manual admin activation before they can log in.

# `resend_confirmation`

# `reset_password_by_code`

# `revoke_all_tokens`

```elixir
@spec revoke_all_tokens(Gamend.Accounts.User.t()) ::
  {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
  | {:error, Ecto.Changeset.t()}
```

Revokes every credential the user holds: all session tokens are deleted and
`token_version` is bumped, which invalidates all previously issued JWT
access and refresh tokens ("log out everywhere").

Returns `{:ok, {user, expired_tokens}}`.

# `revoke_all_user_sessions`

# `search_users`

# `serialize_user_payload`

# `set_uploaded_avatar`

# `set_user_age`

# `set_user_offline`

# `set_user_online`

# `sign_in_id`

# `signed_in?`

# `sudo_mode?`

```elixir
@spec sudo_mode?(Gamend.Accounts.User.t()) :: boolean()
```

Checks whether the user is in sudo mode.

With one argument, the window is the one a sudo form is submitted in:
`sudo_mode_minutes/0` plus ten minutes to fill the form in. The limit can be
given as second argument in minutes (negative, as an offset from now).

# `sudo_mode?`

```elixir
@spec sudo_mode?(Gamend.Accounts.User.t(), integer()) :: boolean()
```

# `sudo_mode_minutes`

```elixir
@spec sudo_mode_minutes() :: pos_integer()
```

How recently a user must have signed in to open a sudo page (`auth.sudo_mode_minutes`).

# `touch_last_seen`

# `touch_last_seen_by_id`

# `unlink_device_id`

# `unlink_provider`

# `update_user`

```elixir
@spec update_user(Gamend.Accounts.User.t(), Gamend.Types.user_update_attrs()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, Ecto.Changeset.t() | term()}
```

Updates a user with the given attributes.

This function applies the `User.admin_changeset/2` then updates the user and
broadcasts the update on success. It returns the same tuple shape as
`Repo.update/1` so callers can pattern-match as before.

## Attributes

See `t:Gamend.Types.user_update_attrs/0` for available fields.

## Examples

    iex> update_user(user, %{display_name: "NewName"})
    {:ok, %User{}}

    iex> update_user(user, %{metadata: %{level: 5}})
    {:ok, %User{}}

`metadata` is the whole map the caller wants, built from `user.metadata`.
What it changes from that map (keys set, changed or removed) is applied to
the map as stored now, under the lock `update_user_metadata/2` writes
under, so a key another writer (core's payments, a plugin) set since the
caller read `user` stays. Answers `{:error, :not_found}` when the user is
gone, or the `before_user_update` hook's refusal.

# `update_user_avatar`

# `update_user_display_name`

# `update_user_email`

```elixir
@spec update_user_email(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, :transaction_aborted}
```

Updates the user email using the given token.

If the token matches, the user email is updated and the token is deleted.

# `update_user_email_by_code`

```elixir
@spec update_user_email_by_code(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, :invalid_code | {:locked, pos_integer()} | Ecto.Changeset.t()}
```

The code `request_user_email_change/4` emailed: the account takes the
address it was sent to, as the emailed link does on the settings page.

- `{:error, :invalid_code}` for a wrong, spent or expired code, or no
  change asked for.
- `{:error, {:locked, seconds}}`: a wrong code counts toward the new
  address's sign-in lockout (`Gamend.Accounts.LoginLockouts`), and the
  failure that locks it voids the code.
- `{:error, changeset}` when another account took the address meanwhile.

# `update_user_metadata`

```elixir
@spec update_user_metadata(Ecto.UUID.t(), (map() -&gt;
                                       map() | :unchanged | {:error, term()})) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, term()}
```

Changes a user's `metadata` from the row as it is stored now.

`fun` gets the stored map (`%{}` for none) and answers the new one,
`:unchanged` to write nothing, or `{:error, reason}` to refuse. It can run
more than once, so it must only compute.

`metadata` is one map that core (payments), plugins and the host all write
their own keys into, and a write replaces all of it: a writer that builds the
map from a user it read earlier puts every other writer's keys back as they
were then. This reads the row, asks `fun`, runs the `before_user_update` hook
with no database lock held, and writes under the user's lock only if the
stored map is still the one `fun` started from. When it is not, it starts
over, up to 5 times, then answers `{:error, :conflict}`.
Calls for one user on one node take turns (`Gamend.Lock.Local.in_turn/2`),
so they do not all read at once and retry in lockstep.

Answers `{:ok, user}` (the stored user when nothing was written),
`{:error, :not_found}`, the refusal, or the hook's or changeset's error.

# `update_user_password`

```elixir
@spec update_user_password(Gamend.Accounts.User.t(), map()) ::
  {:ok, {Gamend.Accounts.User.t(), [Gamend.Accounts.UserToken.t()]}}
  | {:error, Ecto.Changeset.t()}
```

Updates the user password.

Returns a tuple with the updated user, as well as a list of expired tokens.

## Examples

    iex> update_user_password(user, %{password: ...})
    {:ok, {%User{}, [...]}}

    iex> update_user_password(user, %{password: "too short"})
    {:error, %Ecto.Changeset{}}

# `update_username`

# `upgrade_anonymous_user_and_deliver`

# `user_activated?`

```elixir
@spec user_activated?(Gamend.Accounts.User.t()) :: boolean()
```

Returns true when the given user is activated or when account activation
is not required. Returns false only when activation is required **and**
the user's `is_activated` flag is `false`.

# `user_exists?`

```elixir
@spec user_exists?(term()) :: boolean()
```

Whether an account with this id exists.

For the contexts that write a row pointing at a user, before they write it.
SQLite — the default adapter — does not report *which* constraint an
`INSERT` violated, only that one was violated, so
`Ecto.Changeset.foreign_key_constraint/2` cannot match it and Ecto raises
`Ecto.ConstraintError` instead of returning a changeset. The declarations in
those schemas are therefore decorative on SQLite (the adapter's own docs say
so), and a bad `user_id` reaching the database surfaced as a 500.

Checking first costs one indexed read and gives the caller a real answer.
It is not a substitute for the foreign key: the row can still be deleted
between this and the write. That race ends where it did before, which is why
the constraint stays declared.

Returns `false` for a malformed id rather than raising, since these ids come
from request bodies and hook arguments.

Goes through `get_user/1` rather than a bare `Repo.exists?`, because this sits
on the hot write paths — a currency grant, a score submission — and
`get_user/1` is cached. A player earning currency during a session was
authenticated moments ago, so their row is already in the cache and this costs
nothing; `Repo.exists?` would take a connection from the pool every time.
Correctness is unchanged: `delete_user/1` invalidates that entry, and a
`nil` lookup is never cached (`cache_match/1`), so a missing user is re-checked
against the database each time rather than being remembered as absent.

# `users_by_ids`

```elixir
@spec users_by_ids([Ecto.UUID.t()]) :: %{
  required(Ecto.UUID.t()) =&gt; Gamend.Accounts.User.t()
}
```

Map of `%{id => %User{}}` for the given ids, for batch name lookups (e.g. admin
tables that hold only a `user_id`). Nil/duplicate ids are ignored.

# `valid_password?`

```elixir
@spec valid_password?(Gamend.Accounts.User.t(), term()) :: boolean()
```

Returns true when `password` matches the user's current password.

# `verify_email_code`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
