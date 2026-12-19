# `Gamend.Accounts.Profile`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/accounts/profile.ex#L1)

Changing what a user shows the world: display name, username, avatar, age and
metadata, and the storage that goes with them.

Split out of `Gamend.Accounts`, which still exposes every function here under
the same name.

# `change_user_display_name`

```elixir
@spec change_user_display_name(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
```

Returns an `%Ecto.Changeset{}` for changing the user display_name.

# `change_username`

```elixir
@spec change_username(Gamend.Accounts.User.t(), map()) :: Ecto.Changeset.t()
```

# `delete_user_storage`

```elixir
@spec delete_user_storage(Ecto.UUID.t()) :: :ok
```

Removes every stored object belonging to `user_id`.

Best-effort, like `prune_user_avatars/2`: a storage backend that is down must
not block an account deletion that has already happened at the database level.

# `merge_metadata`

```elixir
@spec merge_metadata(Gamend.Accounts.User.t(), map()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, term()}
```

Merges `patch` into the user's metadata, leaving untouched every key it does
not mention.

The counterpart to `Gamend.Lobbies.merge_metadata/2`, and for the same
reason: `metadata` is one shared map, so a writer that replaces it wipes keys
belonging to code it has never heard of. Top-level merge, serialized so two
concurrent merges cannot lose each other.

# `pick_avatar_icon`

```elixir
@spec pick_avatar_icon(Gamend.Accounts.User.t(), String.t(), String.t() | nil) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error,
     :unknown_icon
     | :unknown_color
     | Ecto.Changeset.t()
     | {:hook_rejected, term()}}
```

One of the icons people pick (`Gamend.Icons.picks/0`) as the user's avatar,
in one of its colours (nil or `""` for none), as the settings page's Save
sets it: its URL (`Gamend.Icons.path/2`) in `profile_url`, the uploaded
pictures it replaces gone from storage. The icon stored already is kept as
it is, nothing written; an icon the user only shows (their id's, while
`profile_url` holds a provider's picture) is written, so the provider's
picture never comes back over it. Refused: `:unknown_icon` for a name not
in the picks, `:unknown_color` for a colour not in `Gamend.Icons.colors/0`,
and whatever the `before_user_update` hook refuses (`update_user_avatar/2`).

# `pick_avatar_picture`

```elixir
@spec pick_avatar_picture(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, :unknown_picture | Ecto.Changeset.t() | {:hook_rejected, term()}}
```

One of the host's pictures as the user's avatar, or its default icon
(`Gamend.Avatars.pickable?/1`), as the host's picker page sets it once it
has checked the picture is theirs to wear: stored in `profile_url` like
an icon, the uploaded pictures it replaces gone from storage. Refused:
`:unknown_picture` for any other URL, and whatever the `before_user_update`
hook refuses (`update_user_avatar/2`).

# `prune_user_avatars`

```elixir
@spec prune_user_avatars(Ecto.UUID.t(), String.t()) :: :ok
```

Delete a user's stored avatar objects except `keep_key`.

Each new avatar gets a fresh random key (`avatars/<user_id>/<rand><ext>`), so
without this the previous upload or mirror copy lingers in storage forever.
Best-effort: a failed cleanup leaves the old object rather than failing the
update that already succeeded.

# `refresh_account_class`

```elixir
@spec refresh_account_class(Gamend.Accounts.User.t()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, term()}
```

Re-derive `account_class` for a user whose stored answer has not changed.

An account graduates on the first of its birth month, and nothing writes to it
on that day — the derivation is a function of the calendar, not of an event.
Call this to bring the denormalised column back in step, from a scheduled
sweep or on login.

# `set_uploaded_avatar`

```elixir
@spec set_uploaded_avatar(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
```

The stored object `key` (`avatars/<user_id>/…`) as the user's avatar, as an
upload or a copy of a provider's picture sets it.

The pictures it replaces are deleted from storage. When it is refused, by
the `before_user_update` hook or the changeset, the object itself is deleted
instead, unless it is the avatar already.

# `set_user_age`

```elixir
@spec set_user_age(Gamend.Accounts.User.t(), map()) ::
  {:ok, Gamend.Accounts.User.t()} | {:error, term()}
```

Record a user's age answer and re-derive what it permits.

Three things happen together, and they have to: the answer is stored, the
denormalised `account_class` is recomputed from it, and `grandfathered_at` is
cleared. That last one is the point — an account that predated the age gate
stops being treated as an adult-by-default the moment it tells us what it
actually is, in whichever direction that goes.

Refuses with `{:error, :age_change_not_allowed}` when the answer would raise
the user's age without a stronger signal than the one already recorded. See
`AgePolicy.may_change_age?/4`: lowering is always allowed, because it only
ever increases protection.

`attrs` must carry `birth_year`, `birth_month` and `age_method`, and should
carry `age_country` — without it the highest digital-consent age in the table
applies, which is the safe reading but not always the right one.

# `update_user_avatar`

```elixir
@spec update_user_avatar(Gamend.Accounts.User.t(), String.t()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
```

Set the user's avatar URL (`profile_url`). Same cache/broadcast/hook path as
other profile edits: the `before_user_update` hook is asked first, with
`%{"profile_url" => url}`, and its refusal comes back as
`{:error, {:hook_rejected, reason}}`.

For a picture just put in storage use `set_uploaded_avatar/2`, which also
deletes the picture replaced, or the new one when it is refused.

# `update_user_display_name`

```elixir
@spec update_user_display_name(Gamend.Accounts.User.t(), map()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
```

Updates the user's display name and broadcasts the change. A
`before_user_update` hook's refusal comes back as
`{:error, {:hook_rejected, reason}}`.

# `update_username`

```elixir
@spec update_username(Gamend.Accounts.User.t(), map()) ::
  {:ok, Gamend.Accounts.User.t()}
  | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
```

Updates the user's unique username handle and broadcasts the change.

Strict, unlike registration: an invalid or taken username returns
`{:error, changeset}` with no generated fallback, so the player can pick
again. Routed through the `before_user_update` hook pipeline, where games
can forbid changes entirely or reject names (profanity, reserved words):
its refusal comes back as `{:error, {:hook_rejected, reason}}`.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
