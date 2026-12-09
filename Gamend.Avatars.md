# `Gamend.Avatars`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/avatars.ex#L1)

What an account's avatar may be, by the host's choice. By default people
upload a picture (`GamendWeb.Features` `user_image_uploads`) or pick one
of the site's icons (`Gamend.Icons.picks/0`), and one who picked none
wears the icon their id gives them (`Gamend.Icons.for_id/1`).

A host with pictures of its own sets them here:

    config :gamend_core, Gamend.Avatars,
      picker: "/pictures",
      picture: {MyHost.Pictures, :shown_url},
      default: "user"

  * `picker`: the host's page where a player picks their picture. With
    one, Settings links there in place of the icons, a client is offered
    no icons and `Accounts.pick_avatar_icon/3` is refused, and an icon
    picked before is shown as `default` (`icons?/0`).
  * `picture`: `{module, function}` given a stored `profile_url`,
    answering the URL to show when it is one of the host's pictures (its
    current address: a picture redrawn since), else nil. Called on every
    avatar shown (`User.public_avatar_url/1`), so a lookup in memory.
  * `default`: the icon (`Gamend.Icons`) everyone without a picture
    wears, the same for all. Without it, each id's own icon.

# `default_url`

```elixir
@spec default_url(String.t() | nil) :: String.t() | nil
```

What someone with no picture of theirs wears: the host's `default` icon,
else the icon user `id` has (`Gamend.Icons.for_id/1`). Nil for no id.

# `icons?`

```elixir
@spec icons?() :: boolean()
```

Whether people pick one of the site's icons as their avatar: no host picker.

# `pickable?`

```elixir
@spec pickable?(term()) :: boolean()
```

Whether `url` may be stored as an avatar picked on the host's page: one
of its pictures (`picture_url/1`), or the default icon (`default_url/1`).

# `picker`

```elixir
@spec picker() :: String.t() | nil
```

The host's page for picking a picture, or nil: core's icons then.

# `picture_url`

```elixir
@spec picture_url(term()) :: String.t() | nil
```

The URL to show for a stored `profile_url` that is one of the host's
pictures (`picture`), else nil.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
