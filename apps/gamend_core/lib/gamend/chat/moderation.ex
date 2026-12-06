defmodule Gamend.Chat.Moderation do
  @moduledoc """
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
  """

  import Ecto.Query

  require Logger

  alias Gamend.Bans
  alias Gamend.Bans.Ban
  alias Gamend.Chat.FilterWord
  alias Gamend.Chat.Moderation.Cache
  alias Gamend.Chat.Moderation.Normalizer
  alias Gamend.Repo

  require Gamend.Chat.FilterSeverity, as: FilterSeverity
  require Gamend.Chat.MatchMode, as: MatchMode

  @priv "priv"

  @bundled_dir "chat_filter"

  # ── Word filter: matching ──────────────────────────────────────────────────

  @doc """
  Run `content` through the blocklist.

  Returns `{:error, :blocked_content}` when a `block` word matches,
  `{:ok, content, flagged_words}` otherwise — `content` has any `mask` hits
  replaced with `***`, and `flagged_words` is non-empty when a `flag` word
  matched (the caller files a report once the message is persisted).

  Masking works on whole whitespace-separated tokens, because a hit is found in
  the normalized form and its offsets do not map back onto the original text.
  If a masked message still matches (a multi-word phrase that no single token
  covers) it is blocked rather than sent through half-masked.
  """
  @spec check_content(String.t()) ::
          {:ok, String.t(), [String.t()]} | {:error, :blocked_content}
  def check_content(content) when is_binary(content) do
    case hits(content) do
      [] ->
        {:ok, content, []}

      hits ->
        if Enum.any?(hits, &(elem(&1, 1) == FilterSeverity.block())) do
          {:error, :blocked_content}
        else
          resolve_non_blocking(content, hits)
        end
    end
  end

  def check_content(content), do: {:ok, content, []}

  defp resolve_non_blocking(content, hits) do
    flagged = for {word, FilterSeverity.flag(), _mode} <- hits, do: word
    mask_words = for {word, FilterSeverity.mask(), _mode} <- hits, do: word

    case mask_words do
      [] ->
        {:ok, content, flagged}

      mask_words ->
        masked = mask_tokens(content, mask_words)

        if Enum.any?(hits(masked), &(elem(&1, 1) == FilterSeverity.mask())) do
          {:error, :blocked_content}
        else
          {:ok, masked, flagged}
        end
    end
  end

  @doc """
  Every blocklist entry matching `content`, as `[{word, severity, match_mode}]`.

  Exposed for the admin "test a phrase" box so it reports exactly what the
  runtime path would do.
  """
  @spec hits(String.t()) :: [{String.t(), String.t(), String.t()}]
  def hits(content) when is_binary(content) do
    normalized = Normalizer.normalize(content)

    (exact_hits(normalized) ++ substring_hits(normalized))
    |> Enum.uniq_by(&elem(&1, 0))
  end

  def hits(_content), do: []

  @doc """
  Whether a name passes the blocklist: no `block` or `mask` word in it
  (`flag` words pass). A name is never shown half-masked, so a mask word
  refuses it as a block word does.

  The name is checked as written and again with `.`, `_` and `-` read as
  spaces, so `exact` words are found inside a handle (`bad_word.42`) and
  `substring` words across its separators (`ba.dword`).
  """
  @spec name_allowed?(term()) :: boolean()
  def name_allowed?(name) when is_binary(name) do
    spaced = String.replace(name, ~r/[._-]+/u, " ")

    (hits(name) ++ hits(spaced))
    |> Enum.all?(&(elem(&1, 1) == FilterSeverity.flag()))
  end

  def name_allowed?(_name), do: true

  @doc """
  Changeset check for a name a player chose: an error on `field` when
  `name_allowed?/1` refuses it.
  """
  @spec validate_name(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_name(changeset, field) do
    Ecto.Changeset.validate_change(changeset, field, fn ^field, value ->
      if name_allowed?(value), do: [], else: [{field, "is not allowed"}]
    end)
  end

  @doc """
  For a name a login brings (a provider's display name, a device's): dropped
  to nil when `name_allowed?/1` refuses it, so the login still goes through.
  """
  @spec scrub_name(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def scrub_name(changeset, field) do
    case Ecto.Changeset.get_change(changeset, field) do
      value when is_binary(value) ->
        if name_allowed?(value),
          do: changeset,
          else: Ecto.Changeset.put_change(changeset, field, nil)

      _ ->
        changeset
    end
  end

  defp exact_hits(""), do: []

  defp exact_hits(normalized) do
    normalized
    |> String.split(" ", trim: true)
    |> Enum.uniq()
    |> Enum.flat_map(fn token ->
      case Cache.lookup_word(token) do
        {severity, MatchMode.exact() = mode} -> [{token, severity, mode}]
        _ -> []
      end
    end)
  end

  defp substring_hits(""), do: []

  defp substring_hits(normalized) do
    case Cache.substring_pattern() do
      nil ->
        []

      pattern ->
        normalized
        |> :binary.matches(pattern)
        |> Enum.map(fn {pos, len} -> :binary.part(normalized, pos, len) end)
        |> Enum.uniq()
        |> Enum.flat_map(fn word ->
          case Cache.lookup_word(word) do
            {severity, mode} -> [{word, severity, mode}]
            nil -> []
          end
        end)
    end
  end

  defp mask_tokens(content, mask_words) do
    content
    |> String.split(~r/(\s+)/u, include_captures: true)
    |> Enum.map_join(fn token ->
      normalized = Normalizer.normalize(token)

      if normalized != "" and Enum.any?(mask_words, &String.contains?(normalized, &1)) do
        "***"
      else
        token
      end
    end)
  end

  # ── Word filter: CRUD ──────────────────────────────────────────────────────

  @doc "List blocklist entries. Filters: `:word`, `:severity`, `:lang`."
  @spec list_filter_words(map(), keyword()) :: [FilterWord.t()]
  def list_filter_words(filters \\ %{}, opts \\ []) do
    filters
    |> filter_words_query()
    |> order_by([w], asc: w.word)
    |> Gamend.Query.page(opts)
    |> Repo.all()
  end

  @doc "Count blocklist entries matching `filters`."
  @spec count_filter_words(map()) :: non_neg_integer()
  def count_filter_words(filters \\ %{}) do
    filters |> filter_words_query() |> Repo.aggregate(:count, :id)
  end

  @doc "Fetch one blocklist entry."
  @spec get_filter_word(Ecto.UUID.t()) :: FilterWord.t() | nil
  def get_filter_word(id), do: Repo.get(FilterWord, id)

  @doc """
  Add a word to the blocklist.

  Rejected with `{:error, :too_many_filter_words}` once
  `max_chat_filter_words` is reached.
  """
  @spec create_filter_word(map()) ::
          {:ok, FilterWord.t()} | {:error, :too_many_filter_words | Ecto.Changeset.t()}
  def create_filter_word(attrs) do
    with :ok <- check_word_capacity(1) do
      %FilterWord{}
      |> FilterWord.changeset(attrs)
      |> Repo.insert()
      |> tap_ok(&Cache.put_word/1)
    end
  end

  @doc "Update a blocklist entry."
  @spec update_filter_word(FilterWord.t(), map()) ::
          {:ok, FilterWord.t()} | {:error, Ecto.Changeset.t()}
  def update_filter_word(%FilterWord{} = word, attrs) do
    previous = word.word

    word
    |> FilterWord.changeset(attrs)
    |> Repo.update()
    |> tap_ok(fn updated ->
      if previous != updated.word, do: Cache.delete_word(previous)
      Cache.put_word(updated)
    end)
  end

  @doc "Remove a blocklist entry."
  @spec delete_filter_word(FilterWord.t()) :: {:ok, FilterWord.t()} | {:error, Ecto.Changeset.t()}
  def delete_filter_word(%FilterWord{} = word) do
    word
    |> Repo.delete()
    |> tap_ok(fn deleted -> Cache.delete_word(deleted.word) end)
  end

  @doc "Delete every blocklist entry with the given `lang` tag. Returns the count."
  @spec delete_filter_words_by_lang(String.t()) :: non_neg_integer()
  def delete_filter_words_by_lang(lang) when is_binary(lang) do
    {count, _} = Repo.delete_all(from(w in FilterWord, where: w.lang == ^lang))
    Cache.reload_words()
    count
  end

  defp filter_words_query(filters) do
    query = from(w in FilterWord)

    query =
      case Gamend.Parse.blank_to_nil(Map.get(filters, :word) || Map.get(filters, "word")) do
        nil ->
          query

        value ->
          pattern = "%#{Repo.escape_like(Normalizer.normalize(value))}%"
          where(query, [w], fragment("? LIKE ? ESCAPE '\\'", w.word, ^pattern))
      end

    query =
      case Gamend.Parse.blank_to_nil(Map.get(filters, :severity) || Map.get(filters, "severity")) do
        nil -> query
        value -> where(query, [w], w.severity == ^value)
      end

    case Gamend.Parse.blank_to_nil(Map.get(filters, :lang) || Map.get(filters, "lang")) do
      nil -> query
      value -> where(query, [w], w.lang == ^value)
    end
  end

  defp check_word_capacity(adding) do
    cap = Gamend.Limits.get(:max_chat_filter_words)

    if cap > 0 and count_filter_words() + adding > cap do
      {:error, :too_many_filter_words}
    else
      :ok
    end
  end

  # ── Word filter: bundled lists ─────────────────────────────────────────────

  @doc """
  Languages with a word list available to import.

  Core vendors `priv/chat_filter/<lang>.txt`; a game adds its own with

      config :gamend_core, :chat_filter_lists, [{:my_game, "priv/chat_filter"}]

  and a game's file wins over core's for the same language. One word a line,
  `#` starts a comment, and a word written `=word` matches only as a whole
  word (`exact`), every other one inside words too (`substring`).
  """
  @spec bundled_languages() :: [String.t()]
  def bundled_languages do
    list_dirs()
    |> Enum.flat_map(&languages_in/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Import the bundled list for `lang`.

  Every word goes through the normal changeset, so `max_chat_filter_word_len`
  applies and duplicates are skipped. Returns `{:ok, imported_count}` or
  `{:error, :unknown_language | :too_many_filter_words}`, or the file error
  when the list cannot be read.
  """
  @spec import_bundled_list(String.t(), String.t()) ::
          {:ok, non_neg_integer()}
          | {:error, :unknown_language | :too_many_filter_words | File.posix()}
  def import_bundled_list(lang, severity \\ FilterSeverity.block()) do
    with {:ok, path} <- list_path(lang),
         {:ok, contents} <- File.read(path) do
      words =
        contents
        |> String.split("\n")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))

      case check_word_capacity(length(words)) do
        :ok -> {:ok, insert_bundled(words, lang, severity)}
        error -> error
      end
    end
  end

  @doc """
  Import every list the game ships (`:chat_filter_lists`) whose language has
  no word in the blocklist yet, as `block` words. Runs at boot
  (`Gamend.Chat.Moderation.Sync`), so a game's lists are on by themselves; a
  language an admin emptied comes back on the next boot, so a game drops a
  list by deleting its file. Answers the languages imported.
  """
  @spec import_game_lists() :: [String.t()]
  def import_game_lists do
    for lang <- game_dirs() |> Enum.flat_map(&languages_in/1) |> Enum.uniq(),
        count_filter_words(%{lang: lang}) == 0,
        reduce: [] do
      done ->
        case import_bundled_list(lang) do
          {:ok, count} ->
            Logger.info("chat filter: imported the game's #{lang} list (#{count} words)")
            [lang | done]

          {:error, reason} ->
            Logger.error("chat filter: the game's #{lang} list not imported: #{inspect(reason)}")
            done
        end
    end
  end

  defp insert_bundled(words, lang, severity) do
    rows =
      words
      |> Enum.map(fn line ->
        {word, mode} =
          case line do
            "=" <> word -> {String.trim(word), MatchMode.exact()}
            word -> {word, MatchMode.substring()}
          end

        %FilterWord{}
        |> FilterWord.changeset(%{
          "word" => word,
          "lang" => lang,
          "severity" => severity,
          "match_mode" => mode
        })
      end)
      |> Enum.filter(& &1.valid?)
      |> Enum.map(fn changeset ->
        now = DateTime.utc_now(:second)

        changeset
        |> Ecto.Changeset.apply_changes()
        |> Map.take([:word, :severity, :match_mode, :lang])
        |> Map.merge(%{id: Gamend.UUIDv7.generate(), inserted_at: now, updated_at: now})
      end)
      |> Enum.uniq_by(& &1.word)

    {count, _} = Repo.insert_all(FilterWord, rows, on_conflict: :nothing, conflict_target: :word)

    # One rebuild for the whole import rather than one per word.
    Cache.reload_words()
    count
  end

  defp list_path(lang) do
    case Enum.find(list_dirs(), &(lang in languages_in(&1))) do
      nil -> {:error, :unknown_language}
      dir -> {:ok, Path.join(dir, lang <> ".txt")}
    end
  end

  defp languages_in(dir) do
    case File.ls(dir) do
      {:ok, files} ->
        for file <- files, String.ends_with?(file, ".txt"), do: Path.rootname(file)

      {:error, _reason} ->
        []
    end
  end

  # The game's directories first: its file wins over core's.
  defp list_dirs, do: game_dirs() ++ core_dirs()

  defp core_dirs, do: [Application.app_dir(:gamend_core, [@priv, @bundled_dir])]

  defp game_dirs do
    for {app, dir} <- Application.get_env(:gamend_core, :chat_filter_lists, []),
        do: Application.app_dir(app, dir)
  end

  # ── Mutes ──────────────────────────────────────────────────────────────────
  #
  # A mute is a chat ban (`Gamend.Bans`, kind `:chat`): stored, cached, expired,
  # kept as history and told to hooks with every other ban. These keep chat's
  # own words and rules: a scope and its room.

  @doc """
  Whether `user_id` is currently muted for the given chat (ETS read).
  """
  @spec muted?(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil) :: boolean()
  defdelegate muted?(user_id, chat_type, chat_ref_id), to: Bans

  @doc """
  Mute `user_id`.

  `scope` is `"global"` (every chat, `scope_ref_id` nil) or one of `"lobby"`,
  `"group"`, `"party"` with the room id as `scope_ref_id`. `attrs` may carry
  `expires_at` (nil means permanent), `reason`, `muted_by` (who did it) and
  `source` (`:admin`, `:room` for a room's own authority, `:plugin` by
  default; see `Gamend.Bans.Ban`).

  Re-muting an already-muted user replaces the existing mute, so a moderator
  can extend or shorten one without unmuting first.
  """
  @spec mute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, map()) ::
          {:ok, Ban.t()} | {:error, Ecto.Changeset.t()}
  def mute_user(user_id, scope, scope_ref_id, attrs \\ %{}) do
    attrs = normalize_attrs(attrs)

    Bans.ban(:chat, to_string(user_id),
      scope: scope,
      scope_ref_id: scope_ref_id,
      expires_at: attrs["expires_at"],
      reason: attrs["reason"],
      by: attrs["muted_by"],
      source: source(attrs["source"])
    )
  end

  defp source(source),
    do: Enum.find(Ban.sources(), :plugin, &(&1 == source or to_string(&1) == source))

  @doc "Lift a mute. Returns `{:ok, count}` — 0 when the user was not muted."
  @spec unmute_user(Ecto.UUID.t(), String.t(), Ecto.UUID.t() | nil, Ecto.UUID.t() | nil) ::
          {:ok, non_neg_integer()}
  def unmute_user(user_id, scope, scope_ref_id \\ nil, by \\ nil) do
    {:ok, lifted} =
      Bans.lift(:chat, to_string(user_id), scope: scope, scope_ref_id: scope_ref_id, by: by)

    {:ok, length(lifted)}
  end

  @doc "Fetch one mute."
  @spec get_mute(Ecto.UUID.t()) :: Ban.t() | nil
  def get_mute(id) do
    case Bans.get(id) do
      %Ban{kind: :chat} = ban -> ban
      _ -> nil
    end
  end

  @doc """
  List mutes, newest first. Filters: `:user_id`, `:scope`, `:scope_ref_id`,
  `:active` (when true, only mutes in force).
  """
  @spec list_mutes(map(), keyword()) :: [Ban.t()]
  def list_mutes(filters \\ %{}, opts \\ []),
    do: filters |> chat_filters() |> Bans.list(opts)

  @doc "Count mutes matching `filters`."
  @spec count_mutes(map()) :: non_neg_integer()
  def count_mutes(filters \\ %{}), do: filters |> chat_filters() |> Bans.count()

  defp chat_filters(filters), do: filters |> normalize_attrs() |> Map.put("kind", :chat)

  # ── Shared helpers ─────────────────────────────────────────────────────────

  @doc false
  def normalize_attrs(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp tap_ok({:ok, value} = result, fun) do
    fun.(value)
    result
  end

  defp tap_ok(result, _fun), do: result
end
