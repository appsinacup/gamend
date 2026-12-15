defmodule Gamend.Tournaments do
  @moduledoc ~S"""
  Bracket tournaments: registration → seeded single-elimination draw → timed
  rounds → champions. See TOURNAMENT_DESIGN.md.

  Core owns the structure (registration, seeding, rounds, deadlines,
  advancement, recurrence). Gameplay and judgment belong to the game: when a
  match becomes playable the `tournament_match_ready` hook fires, the game
  plays it however it wants (a lobby, solo runs, anything) and reports the
  verdict with `resolve_match/2`. Unresolved matches past their deadline_at fire
  `tournament_match_expired` for the game to adjudicate; the tournament's
  `deadline_policy` applies only if it doesn't.

  Realtime: entry leaders receive `{:tournament_event, event, payload}` on the
  `"tournaments:user:<user_id>"` PubSub topic (forwarded by the user channel
  as `tournament_*` events). Anyone watching a tournament, entered or not,
  gets these on `"tournament:<id>"` (`subscribe_tournament/1`):

  - `{:tournament_changed, payload}`: its state, its settings or its number of
    entries moved. Once for a burst (`Gamend.Coalesce`), with the values as
    they are when it is sent
  - `{:tournament_match_resolved, payload}`: a match got its result
  - `{:tournament_deleted, payload}`


  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @doc ~S"""
    Applies any due state transition to one tournament and returns the current
    row. Called lazily from API paths and periodically from `tick/0`.
    
  """
  @spec advance_lifecycle(Gamend.Tournaments.Tournament.t(), DateTime.t()) ::
          Gamend.Tournaments.Tournament.t()
  def advance_lifecycle(_tournament, _now \\ DateTime.utc_now()) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.advance_lifecycle/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Rounds needed to win a bracket of `size` slots (2→1, 4→2, 8→3).
  """
  @spec bracket_rounds(pos_integer()) :: pos_integer()
  def bracket_rounds(_size) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.bracket_rounds/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Smallest power of two seating `n` entries, min 2, capped at `max`.
  """
  @spec bracket_size_for(pos_integer(), pos_integer()) :: pos_integer()
  def bracket_size_for(_n, _max) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.bracket_size_for/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Cancels a tournament (terminal, no hooks fired, no recurrence spawn).
  """
  @spec cancel_tournament(Gamend.Tournaments.Tournament.t()) ::
          {:ok, Gamend.Tournaments.Tournament.t()} | {:error, term()}
  def cancel_tournament(_tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.cancel_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec change_tournament(Gamend.Tournaments.Tournament.t(), map()) :: Ecto.Changeset.t()
  def change_tournament(_tournament, _attrs \\ %{}) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.change_tournament/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_brackets(Ecto.UUID.t()) :: non_neg_integer()
  def count_brackets(_tournament_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.count_brackets/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts entries. Accepts the same `:state` and `:search` options as the listing.
  """
  @spec count_entries(
          Ecto.UUID.t(),
          keyword()
        ) :: non_neg_integer()
  def count_entries(_tournament_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.count_entries/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Counts distinct tournament slugs.
  """
  @spec count_tournament_groups() :: non_neg_integer()
  def count_tournament_groups() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.count_tournament_groups/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec count_tournaments(keyword()) :: non_neg_integer()
  def count_tournaments(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.count_tournaments/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec create_tournament(map()) ::
          {:ok, Gamend.Tournaments.Tournament.t()} | {:error, Ecto.Changeset.t()}
  def create_tournament(_attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.create_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec delete_tournament(Gamend.Tournaments.Tournament.t()) ::
          {:ok, Gamend.Tournaments.Tournament.t()} | {:error, term()}
  def delete_tournament(_tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.delete_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Entries by id, for rendering a bracket without loading the whole field.
  """
  @spec entries_by_id(Ecto.UUID.t(), [Ecto.UUID.t()]) :: %{
          required(Ecto.UUID.t()) => Gamend.Tournaments.Entry.t()
        }
  def entries_by_id(_tournament_id, _entry_ids) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Tournaments.entries_by_id/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_bracket(Ecto.UUID.t(), integer()) :: Gamend.Tournaments.Bracket.t() | nil
  def get_bracket(_tournament_id, _index) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Bracket{
            id: "",
            tournament_id: "",
            index: 0,
            size: 8,
            inserted_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.get_bracket/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_entry(Ecto.UUID.t(), Ecto.UUID.t()) :: Gamend.Tournaments.Entry.t() | nil
  def get_entry(_tournament_id, _leader_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Entry{
            id: "",
            tournament_id: "",
            leader_id: "",
            seed: nil,
            bracket_index: nil,
            wins: 0,
            state: "registered",
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.get_entry/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_match(Ecto.UUID.t()) :: Gamend.Tournaments.Match.t() | nil
  def get_match(_match_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Match{
            id: "",
            tournament_id: "",
            bracket_index: 0,
            round: 1,
            slot: 0,
            a_entry_id: nil,
            b_entry_id: nil,
            winner_entry_id: nil,
            ready_at: nil,
            expired_at: nil,
            resolved_at: nil,
            deadline_at: ~U[1970-01-01 00:00:00Z],
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.get_match/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_tournament(Ecto.UUID.t()) :: Gamend.Tournaments.Tournament.t() | nil
  def get_tournament(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Tournament{
            id: "",
            slug: "",
            title: "",
            description: "",
            state: "scheduled",
            registration_opens_at: nil,
            starts_at: nil,
            ends_at: nil,
            recur: nil,
            max_entries: nil,
            team_size: 1,
            bracket_size: 8,
            round_window_sec: 3600,
            deadline_policy: "forfeit_both",
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.get_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec get_tournament!(Ecto.UUID.t()) :: Gamend.Tournaments.Tournament.t()
  def get_tournament!(_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.get_tournament!/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The current occurrence for a slug: the latest one that is not finished or
    cancelled, falling back to the most recent row.
    
  """
  @spec get_tournament_by_slug(String.t()) :: Gamend.Tournaments.Tournament.t() | nil
  def get_tournament_by_slug(_slug) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Tournament{
            id: "",
            slug: "",
            title: "",
            description: "",
            state: "scheduled",
            registration_opens_at: nil,
            starts_at: nil,
            ends_at: nil,
            recur: nil,
            max_entries: nil,
            team_size: 1,
            bracket_size: 8,
            round_window_sec: 3600,
            deadline_policy: "forfeit_both",
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.get_tournament_by_slug/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Registers `user` as an entry leader.
    
    The seat is taken first, under the tournament's join lock with the
    capacity and duplicate checks, and only then does the
    `before_tournament_register` pipeline run (games gate or charge entry
    there), outside any lock, with the seat held: a full tournament, closed
    registration or a repeated request is refused before it and never reaches
    it. When the hook refuses (or raises, or times out) the seat is given back
    and its refusal answered; in a tournament drawn while the hook ran, the
    refused entry forfeits its match instead. `after_tournament_register` fires
    only once the hook allowed it.
    
    Refuses with `:registration_closed`, `:already_registered`,
    `:tournament_full`, `:not_found` (deleted meanwhile), a changeset, or
    `{:hook_rejected, reason}` with the hook's own reason. A guest is refused
    with `:account_required` where the host requires an account to enter
    (`Gamend.AccountRequired`, `:tournaments`), before anything else.
    
  """
  @spec join_tournament(Gamend.Accounts.User.t(), Gamend.Tournaments.Tournament.t()) ::
          {:ok, Gamend.Tournaments.Entry.t()}
          | {:error,
             :account_required
             | :registration_closed
             | :already_registered
             | :tournament_full
             | :not_found
             | Ecto.Changeset.t()
             | {:hook_rejected, term()}}
  def join_tournament(_user, _tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Entry{
               id: "",
               tournament_id: "",
               leader_id: "",
               seed: nil,
               bracket_index: nil,
               wins: 0,
               state: "registered",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.join_tournament/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Withdraws `user`'s entry. Only before the draw; `before_tournament_leave` can
    veto, answered as `{:hook_rejected, reason}`.
    
  """
  @spec leave_tournament(Gamend.Accounts.User.t(), Gamend.Tournaments.Tournament.t()) ::
          {:ok, Gamend.Tournaments.Tournament.t()}
          | {:error, :not_registered | :already_drawn | :not_found | {:hook_rejected, term()}}
  def leave_tournament(_user, _tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.leave_tournament/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Brackets for a tournament. Options: `:page`, `:page_size`.
  """
  @spec list_brackets(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Tournaments.Bracket.t()]
  def list_brackets(_tournament_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_brackets/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Entries for a tournament, oldest first (registration order = seed rank).
    
    Options: `:page`, `:page_size` (capped at 100), `:state`, plus
    
      * `:search` — filter by leader name (display name or username)
      * `:preload_leader` — preload the leader, for callers that render names
      * `:order` — `:bracket` groups drawn entries by bracket and seed instead
    
    
  """
  @spec list_entries(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Tournaments.Entry.t()]
  def list_entries(_tournament_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_entries/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Matches for a tournament, bracket-major order.
    
    Options: `:bracket_index` (single bracket), `:bracket_indexes` (several).
    
  """
  @spec list_matches(
          Ecto.UUID.t(),
          keyword()
        ) :: [Gamend.Tournaments.Match.t()]
  def list_matches(_tournament_id, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_matches/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Every occurrence of a slug, newest first.
  """
  @spec list_occurrences(String.t()) :: [Gamend.Tournaments.Tournament.t()]
  def list_occurrences(_slug) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_occurrences/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Tournaments grouped by slug — one entry per tournament *type*, the way
    leaderboard seasons are grouped.
    
    Each group carries the newest occurrence's title/description, the id of the
    occurrence to open by default (the live one, else the newest), and how many
    editions exist.
    
  """
  @spec list_tournament_groups(keyword()) :: [map()]
  def list_tournament_groups(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_tournament_groups/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec list_tournaments(keyword()) :: [Gamend.Tournaments.Tournament.t()]
  def list_tournaments(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.list_tournaments/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The match a slot reaches in `round` (standard folding).
  """
  @spec match_index(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def match_index(_slot, _round) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.match_index/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The match struct with tournament and both entries preloaded (hook payload).
  """
  @spec match_payload(Gamend.Tournaments.Tournament.t(), Gamend.Tournaments.Match.t()) ::
          Gamend.Tournaments.Match.t()
  def match_payload(_tournament, _match) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.match_payload/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Moves `from_user_id`'s entries onto `to_user_id`, the way a guest's play
    joins the account they log in to (`Gamend.Accounts.GuestMerge`). An entry
    in a tournament the account has not entered becomes the account's, with
    its seed, bracket, wins and matches (a game's match metadata keyed by the
    entry's id with them), so a guest who joined, or is playing, goes on as the
    account. No hook fires: the entry was registered once.
    
    Where the account has its own entry in that tournament, the account's
    stands and the guest's leaves the field: withdrawn before the draw (its
    seat given back), forfeited while it runs (its opponent advances, as
    against a withdrawal), and left to go with the guest account once the
    tournament is over. Answers how many entries reached the account.
    
  """
  @spec merge_user_entries(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def merge_user_entries(_from_user_id, _to_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.merge_user_entries/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The caller's current unresolved match (their entry filled in a slot), if any.
  """
  @spec my_match(Gamend.Tournaments.Tournament.t(), Ecto.UUID.t()) ::
          Gamend.Tournaments.Match.t() | nil
  def my_match(_tournament, _user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if :erlang.phash2(make_ref(), 2) == 0,
          do: nil,
          else: %Gamend.Tournaments.Match{
            id: "",
            tournament_id: "",
            bracket_index: 0,
            round: 1,
            slot: 0,
            a_entry_id: nil,
            b_entry_id: nil,
            winner_entry_id: nil,
            ready_at: nil,
            expired_at: nil,
            resolved_at: nil,
            deadline_at: ~U[1970-01-01 00:00:00Z],
            metadata: %{},
            inserted_at: ~U[1970-01-01 00:00:00Z],
            updated_at: ~U[1970-01-01 00:00:00Z]
          }

      _ ->
        raise "Gamend.Tournaments.my_match/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    When `tournament` stops playing: its `ends_at`, else its last round's
    deadline (`round_deadline/2`, `bracket_rounds/1` of its bracket size).
    nil with no start or no bracket size.
    
  """
  @spec play_ends_at(Gamend.Tournaments.Tournament.t()) :: DateTime.t() | nil
  def play_ends_at(_tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.play_ends_at/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Reopens a cancelled tournament.
    
    A tournament that was never drawn goes back to `registration`; one that
    already has a bracket resumes at `running`, so an accidental cancel does not
    throw away the draw. Any due transition is applied immediately afterwards.
    
  """
  @spec reopen_tournament(Gamend.Tournaments.Tournament.t()) ::
          {:ok, Gamend.Tournaments.Tournament.t()} | {:error, term()}
  def reopen_tournament(_tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.reopen_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Records the verdict for a match: the winning entry's id, or `:no_winner`
    (double forfeit — the next round's seat stays empty and cascades as a bye).
    
    First write wins; anything later returns `{:error, :already_resolved}`. The
    `before_tournament_result` pipeline can veto, leaving the match open: its
    reason comes back as `{:hook_rejected, reason}`.
    
  """
  @spec resolve_match(Ecto.UUID.t(), Ecto.UUID.t() | :no_winner) ::
          {:ok, Gamend.Tournaments.Match.t()}
          | {:error, :not_found | :already_resolved | :invalid_winner | {:hook_rejected, term()}}
  def resolve_match(_match_id, _winner) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Match{
               id: "",
               tournament_id: "",
               bracket_index: 0,
               round: 1,
               slot: 0,
               a_entry_id: nil,
               b_entry_id: nil,
               winner_entry_id: nil,
               ready_at: nil,
               expired_at: nil,
               resolved_at: nil,
               deadline_at: ~U[1970-01-01 00:00:00Z],
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.resolve_match/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Unix-independent deadline_at for `round`, anchored to `starts_at`.
  """
  @spec round_deadline(Gamend.Tournaments.Tournament.t(), pos_integer()) :: DateTime.t()
  def round_deadline(_tournament, _round) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.round_deadline/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Matches in `round` of a bracket of `size` slots.
  """
  @spec round_matches(pos_integer(), pos_integer()) :: pos_integer()
  def round_matches(_size, _round) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Tournaments.round_matches/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    When `round` becomes playable (its window start).
  """
  @spec round_opens_at(Gamend.Tournaments.Tournament.t(), pos_integer()) :: DateTime.t()
  def round_opens_at(_tournament, _round) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Tournaments.round_opens_at/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Standard single-elimination seeding order for a power-of-two `size`:
    slot `i` holds this seed rank (1-based); top seeds are spread apart.
    
  """
  @spec standard_seed_order(pos_integer()) :: [pos_integer()]
  def standard_seed_order(_size) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Tournaments.standard_seed_order/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Final (or current) placements: champions first, then by wins.
  """
  @spec standings(Gamend.Tournaments.Tournament.t()) :: map()
  def standings(_tournament) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Tournaments.standings/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Aggregate counts for the admin dashboard.
    
    Four grouped/filtered queries, all index-backed (`tournaments.state`,
    `tournament_entries.state`, and the partial `tournament_matches` index on
    open matches).
    
  """
  @spec stats() :: %{
          tournaments: map(),
          entries: map(),
          matches: %{
            total: non_neg_integer(),
            open: non_neg_integer(),
            overdue: non_neg_integer()
          }
        }
  def stats() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Tournaments.stats/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Subscribe to one tournament's changes, as its watchers get them (see the moduledoc).
  """
  @spec subscribe_tournament(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_tournament(_tournament_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Tournaments.subscribe_tournament/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Periodic driver, called by `Gamend.Tournaments.Ticker`. Runs every
    transition, match-ready firing, deadline_at sweep, and recurrence spawn that is
    due. Serialized cluster-wide so hooks fire once.
    
  """
  @spec tick(DateTime.t()) :: :ok
  def tick(_now \\ DateTime.utc_now()) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Tournaments.tick/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Deep-merges `map` into the match's metadata (game scratch space).
    
    Serialized per match and merged recursively so concurrent writers touching
    different nested keys (e.g. each player's run under `"runs"`) never clobber
    each other.
    
  """
  @spec update_match_metadata(Ecto.UUID.t(), map()) ::
          {:ok, Gamend.Tournaments.Match.t()} | {:error, term()}
  def update_match_metadata(_match_id, _map) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Match{
               id: "",
               tournament_id: "",
               bracket_index: 0,
               round: 1,
               slot: 0,
               a_entry_id: nil,
               b_entry_id: nil,
               winner_entry_id: nil,
               ready_at: nil,
               expired_at: nil,
               resolved_at: nil,
               deadline_at: ~U[1970-01-01 00:00:00Z],
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.update_match_metadata/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec update_tournament(Gamend.Tournaments.Tournament.t(), map()) ::
          {:ok, Gamend.Tournaments.Tournament.t()} | {:error, Ecto.Changeset.t()}
  def update_tournament(_tournament, _attrs) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else:
            {:ok,
             %Gamend.Tournaments.Tournament{
               id: "",
               slug: "",
               title: "",
               description: "",
               state: "scheduled",
               registration_opens_at: nil,
               starts_at: nil,
               ends_at: nil,
               recur: nil,
               max_entries: nil,
               team_size: 1,
               bracket_size: 8,
               round_window_sec: 3600,
               deadline_policy: "forfeit_both",
               metadata: %{},
               inserted_at: ~U[1970-01-01 00:00:00Z],
               updated_at: ~U[1970-01-01 00:00:00Z]
             }}

      _ ->
        raise "Gamend.Tournaments.update_tournament/2 is a stub - only available at runtime on Gamend"
    end
  end
end
