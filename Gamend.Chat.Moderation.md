# `Gamend.Chat.Moderation`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/chat/moderation.ex#L1)

Chat word filter and mutes.

The enforcement side of chat moderation: an admin-managed blocklist checked
against every outgoing message, and mutes that silence a sender globally or
in one lobby/group/party. Both are checked in `Gamend.Chat.send_message/2`
before the message is persisted, so nothing unmoderated reaches the database
or PubSub. A mute is a chat ban (`Gamend.Bans`, kind `:chat`).

Reports live in `Gamend.Chat.Reports`.

The same blocklist keeps names clean (`name_allowed?/1`): usernames
(`Gamend.Accounts.Username`), display names, group and lobby titles and
group descriptions are refused, or dropped where a login sets them, when a
`block` or `mask` word is in them.

Blocklist writes go to the database first and are then mirrored into
`Gamend.Chat.Moderation.Cache` (ETS + PubSub), which is what the per-message
path actually reads; mutes are cached by `Gamend.Bans.Cache`.

# `bundled_languages`

```elixir
@spec bundled_languages() :: [String.t()]
```

Languages with a word list available to import.

Core vendors `priv/chat_filter/<lang>.txt`; a game adds its own with

    config :gamend_core, :chat_filter_lists, [{:my_game, "priv/chat_filter"}]

and a game's file wins over core's for the same language. One word a line,
`#` starts a comment, and a word written `=word` matches only as a whole
word (`exact`), every other one inside words too (`substring`).

# `check_content`

```elixir
@spec check_content(String.t()) ::
  {:ok, String.t(), [String.t()]} | {:error, :blocked_content}
```

Run `content` through the blocklist.

Returns `{:error, :blocked_content}` when a `block` word matches,
`{:ok, content, flagged_words}` otherwise — `content` has any `mask` hits
replaced with `***`, and `flagged_words` is non-empty when a `flag` word
matched (the caller files a report once the message is persisted).

Masking works on whole whitespace-separated tokens, because a hit is found in
the normalized form and its offsets do not map back onto the original text.
If a masked message still matches (a multi-word phrase that no single token
covers) it is blocked rather than sent through half-masked.

# `count_filter_words`

```elixir
@spec count_filter_words(map()) :: non_neg_integer()
```

Count blocklist entries matching `filters`.

# `count_mutes`

```elixir
@spec count_mutes(map()) :: non_neg_integer()
```

Count mutes matching `filters`.

# `create_filter_word`

```elixir
@spec create_filter_word(map()) ::
  {:ok, Gamend.Chat.FilterWord.t()}
  | {:error, :too_many_filter_words | Ecto.Changeset.t()}
```

Add a word to the blocklist.

Rejected with `{:error, :too_many_filter_words}` once
`max_chat_filter_words` is reached.

# `delete_filter_word`

```elixir
@spec delete_filter_word(Gamend.Chat.FilterWord.t()) ::
  {:ok, Gamend.Chat.FilterWord.t()} | {:error, Ecto.Changeset.t()}
```

Remove a blocklist entry.

# `delete_filter_words_by_lang`

```elixir
@spec delete_filter_words_by_lang(String.t()) :: non_neg_integer()
```

Delete every blocklist entry with the given `lang` tag. Returns the count.

# `get_filter_word`

```elixir
@spec get_filter_word(Ecto.UUID.t()) :: Gamend.Chat.FilterWord.t() | nil
```

Fetch one blocklist entry.

# `get_mute`

```elixir
@spec get_mute(Ecto.UUID.t()) :: Gamend.Bans.Ban.t() | nil
```

Fetch one mute.

# `hits`

```elixir
@spec hits(String.t()) :: [{String.t(), String.t(), String.t()}]
```

Every blocklist entry matching `content`, as `[{word, severity, match_mode}]`.

Exposed for the admin "test a phrase" box so it reports exactly what the
runtime path would do.

# `import_bundled_list`

```elixir
@spec import_bundled_list(String.t(), String.t()) ::
  {:ok, non_neg_integer()}
  | {:error, :unknown_language | :too_many_filter_words | File.posix()}
```

Import the bundled list for `lang`.

Every word goes through the normal changeset, so `max_chat_filter_word_len`
applies and duplicates are skipped. Returns `{:ok, imported_count}` or
`{:error, :unknown_language | :too_many_filter_words}`, or the file error
when the list cannot be read.

# `import_game_lists`

```elixir
@spec import_game_lists() :: [String.t()]
```

Import every list the game ships (`:chat_filter_lists`) whose language has
no word in the blocklist yet, as `block` words. Runs at boot
(`Gamend.Chat.Moderation.Sync`), so a game's lists are on by themselves; a
language an admin emptied comes back on the next boot, so a game drops a
list by deleting its file. Answers the languages imported.

# `list_filter_words`

```elixir
@spec list_filter_words(map(), keyword()) :: [Gamend.Chat.FilterWord.t()]
```

List blocklist entries. Filters: `:word`, `:severity`, `:lang`.

# `list_mutes`

```elixir
@spec list_mutes(map(), keyword()) :: [Gamend.Bans.Ban.t()]
```

List mutes, newest first. Filters: `:user_id`, `:scope`, `:scope_ref_id`,
`:active` (when true, only mutes in force).

# `mute_user`

```elixir
@spec mute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, map()) ::
  {:ok, Gamend.Bans.Ban.t()} | {:error, Ecto.Changeset.t()}
```

Mute `user_id`.

`scope` is `"global"` (every chat, `scope_ref_id` nil) or one of `"lobby"`,
`"group"`, `"party"` with the room id as `scope_ref_id`. `attrs` may carry
`expires_at` (nil means permanent), `reason`, `muted_by` (who did it) and
`source` (`:admin`, `:room` for a room's own authority, `:plugin` by
default; see `Gamend.Bans.Ban`).

Re-muting an already-muted user replaces the existing mute, so a moderator
can extend or shorten one without unmuting first.

# `muted?`

```elixir
@spec muted?(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil) :: boolean()
```

Whether `user_id` is currently muted for the given chat (ETS read).

# `name_allowed?`

```elixir
@spec name_allowed?(term()) :: boolean()
```

Whether a name passes the blocklist: no `block` or `mask` word in it
(`flag` words pass). A name is never shown half-masked, so a mask word
refuses it as a block word does.

The name is checked as written and again with `.`, `_` and `-` read as
spaces, so `exact` words are found inside a handle (`bad_word.42`) and
`substring` words across its separators (`ba.dword`).

# `scrub_name`

```elixir
@spec scrub_name(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
```

For a name a login brings (a provider's display name, a device's): dropped
to nil when `name_allowed?/1` refuses it, so the login still goes through.

# `unmute_user`

```elixir
@spec unmute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, Ecto.UUID.t() | nil) ::
  {:ok, non_neg_integer()}
```

Lift a mute. Returns `{:ok, count}` — 0 when the user was not muted.

# `update_filter_word`

```elixir
@spec update_filter_word(Gamend.Chat.FilterWord.t(), map()) ::
  {:ok, Gamend.Chat.FilterWord.t()} | {:error, Ecto.Changeset.t()}
```

Update a blocklist entry.

# `validate_name`

```elixir
@spec validate_name(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
```

Changeset check for a name a player chose: an error on `field` when
`name_allowed?/1` refuses it.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
