defmodule Gamend.Tournaments do
  @moduledoc """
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
  """

  import Bitwise
  import Ecto.Query, warn: false
  require Logger

  use Nebulex.Caching, cache: Gamend.Cache

  alias Gamend.Accounts.User
  alias Gamend.Clock
  alias Gamend.Lock
  alias Gamend.Repo
  alias Gamend.Tournaments.Bracket
  alias Gamend.Tournaments.Entry
  alias Gamend.Tournaments.Match
  alias Gamend.Tournaments.Tournament

  alias Crontab.CronExpression.Parser, as: CronParser
  alias Crontab.Scheduler, as: CronScheduler

  require Gamend.Tournaments.DeadlinePolicy, as: DeadlinePolicy
  require Gamend.Tournaments.EntryState, as: EntryState
  require Gamend.Tournaments.TournamentState, as: TournamentState
  require Gamend.Realtime.RealtimeEvent, as: RealtimeEvent

  @global "global"

  # Cached reads keyed by a version counter bumped on every tournament-row write,
  # so any write (single or bulk) invalidates all cached tournament rows at once.
  defp tournament_cache_version, do: Gamend.Cache.get!({:tournaments, :version}) || 1
  defp bump_tournament_cache, do: Gamend.Cache.bump_version({:tournaments, :version})

  # Hook dispatches and broadcasts must never run while a lock/transaction is
  # open: the hook runs in another process, and anything it writes contends
  # with the very transaction that spawned it (a game resolving a match from
  # `tournament_match_ready` would block on the draw's advisory lock). They
  # wait for the commit (`Gamend.AfterCommit`), which also means observers
  # never see uncommitted state, and a rollback drops them.
  defp defer(fun) when is_function(fun, 0), do: Gamend.AfterCommit.defer(fun)

  # ── CRUD (admin / hooks) ──────────────────────────────────────────────────

  @spec create_tournament(map()) :: {:ok, Tournament.t()} | {:error, Ecto.Changeset.t()}
  def create_tournament(attrs) do
    %Tournament{}
    |> Tournament.changeset(attrs)
    |> Repo.insert()
    |> tap_bump_tournament()
  end

  @spec update_tournament(Tournament.t(), map()) ::
          {:ok, Tournament.t()} | {:error, Ecto.Changeset.t()}
  def update_tournament(%Tournament{} = tournament, attrs) do
    with {:ok, updated} <-
           tournament
           |> Tournament.changeset(attrs)
           |> Repo.update()
           |> tap_bump_tournament() do
      broadcast_changed(updated.id)
      {:ok, updated}
    end
  end

  @spec delete_tournament(Tournament.t()) :: {:ok, Tournament.t()} | {:error, term()}
  def delete_tournament(%Tournament{} = tournament) do
    with {:ok, deleted} <-
           Repo.rescue_stale(:not_found, fn -> Repo.delete_giving_way(tournament) end)
           |> tap_bump_tournament() do
      Gamend.Broadcast.publish(
        tournament_topic(deleted.id),
        {:tournament_deleted, tournament_ref(deleted)}
      )

      {:ok, deleted}
    end
  end

  # Bump the tournament cache version on any successful tournament-row write.
  defp tap_bump_tournament({:ok, _} = result) do
    bump_tournament_cache()
    result
  end

  defp tap_bump_tournament(other), do: other

  @doc "Cancels a tournament (terminal, no hooks fired, no recurrence spawn)."
  @spec cancel_tournament(Tournament.t()) :: {:ok, Tournament.t()} | {:error, term()}
  def cancel_tournament(%Tournament{} = tournament) do
    with {:ok, cancelled} <-
           update_state(tournament, TournamentState.cancelled(), any_state: true) do
      broadcast_tournament(cancelled, RealtimeEvent.tournament_updated())
      {:ok, cancelled}
    end
  end

  @doc """
  Reopens a cancelled tournament.

  A tournament that was never drawn goes back to `registration`; one that
  already has a bracket resumes at `running`, so an accidental cancel does not
  throw away the draw. Any due transition is applied immediately afterwards.
  """
  @spec reopen_tournament(Tournament.t()) :: {:ok, Tournament.t()} | {:error, term()}
  def reopen_tournament(%Tournament{state: TournamentState.cancelled()} = tournament) do
    state =
      if count_brackets(tournament.id) > 0,
        do: TournamentState.running(),
        else: TournamentState.registration()

    with {:ok, reopened} <- update_state(tournament, state) do
      broadcast_tournament(reopened, RealtimeEvent.tournament_updated())
      {:ok, advance_lifecycle(reopened)}
    end
  end

  def reopen_tournament(%Tournament{}), do: {:error, :not_cancelled}

  @spec change_tournament(Tournament.t(), map()) :: Ecto.Changeset.t()
  def change_tournament(%Tournament{} = tournament, attrs \\ %{}),
    do: Tournament.changeset(tournament, attrs)

  @spec get_tournament(Ecto.UUID.t()) :: Tournament.t() | nil
  @decorate cacheable(
              key: {:tournaments, :get, tournament_cache_version(), id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_tournament(id) when is_binary(id), do: Repo.get(Tournament, id)

  @spec get_tournament!(Ecto.UUID.t()) :: Tournament.t()
  def get_tournament!(id) when is_binary(id) do
    case get_tournament(id) do
      %Tournament{} = tournament -> tournament
      nil -> raise Ecto.NoResultsError, queryable: Tournament
    end
  end

  @doc """
  The current occurrence for a slug: the latest one that is not finished or
  cancelled, falling back to the most recent row.
  """
  @spec get_tournament_by_slug(String.t()) :: Tournament.t() | nil
  def get_tournament_by_slug(slug) when is_binary(slug) do
    slug = Gamend.Slug.normalize(slug)

    from(t in Tournament,
      where: t.slug == ^slug,
      order_by: [
        asc: fragment("CASE WHEN ? IN ('finished','cancelled') THEN 1 ELSE 0 END", t.state),
        desc: t.starts_at,
        desc: t.id
      ],
      limit: 1
    )
    |> Repo.one()
  end

  @spec list_tournaments(keyword()) :: [Tournament.t()]
  def list_tournaments(opts \\ []) do
    base_tournaments_query(opts)
    |> order_by([t], desc: t.starts_at, desc: t.id)
    |> Gamend.Query.page(opts)
    |> Repo.all()
  end

  @doc """
  Tournaments grouped by slug — one entry per tournament *type*, the way
  leaderboard seasons are grouped.

  Each group carries the newest occurrence's title/description, the id of the
  occurrence to open by default (the live one, else the newest), and how many
  editions exist.
  """
  @spec list_tournament_groups(keyword()) :: [map()]
  def list_tournament_groups(opts \\ []) do
    page = Keyword.get(opts, :page, 1)
    page_size = min(Keyword.get(opts, :page_size, 25), 100)

    slugs =
      from(t in Tournament,
        select: t.slug,
        group_by: t.slug,
        order_by: [desc: max(t.starts_at)],
        limit: ^page_size,
        offset: ^(max(page - 1, 0) * page_size)
      )
      |> Repo.all()

    Enum.map(slugs, &build_group_info/1)
  end

  defp build_group_info(slug) do
    occurrences = list_occurrences(slug)
    latest = List.first(occurrences)

    current =
      Enum.find(
        occurrences,
        &(&1.state not in [TournamentState.finished(), TournamentState.cancelled()])
      )

    %{
      slug: slug,
      title: latest.title,
      description: latest.description,
      icon_url: latest.icon_url,
      state: (current || latest).state,
      # The schedule of the edition the card opens: registration from
      # `registration_opens_at` to `starts_at`, play to `play_ends_at`.
      registration_opens_at: (current || latest).registration_opens_at,
      starts_at: (current || latest).starts_at,
      play_ends_at: play_ends_at(current || latest),
      current_id: (current || latest).id,
      latest_id: latest.id,
      edition_count: length(occurrences),
      entry_count: count_entries((current || latest).id)
    }
  end

  @doc "Every occurrence of a slug, newest first."
  @spec list_occurrences(String.t()) :: [Tournament.t()]
  def list_occurrences(slug) when is_binary(slug) do
    from(t in Tournament,
      where: t.slug == ^slug,
      order_by: [desc: t.starts_at, desc: t.id]
    )
    |> Repo.all()
  end

  @doc "Counts distinct tournament slugs."
  @spec count_tournament_groups() :: non_neg_integer()
  def count_tournament_groups do
    from(t in Tournament, select: t.slug, group_by: t.slug) |> Repo.all() |> length()
  end

  @spec count_tournaments(keyword()) :: non_neg_integer()
  def count_tournaments(opts \\ []) do
    base_tournaments_query(opts) |> Repo.aggregate(:count) || 0
  end

  defp base_tournaments_query(opts) do
    Tournament
    |> maybe_filter(:state, Keyword.get(opts, :state))
    |> maybe_filter(:slug, Keyword.get(opts, :slug))
  end

  defp maybe_filter(query, _field, nil), do: query
  defp maybe_filter(query, field, value), do: where(query, [t], field(t, ^field) == ^value)

  # ── Registration ──────────────────────────────────────────────────────────

  @doc """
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
  @spec join_tournament(User.t(), Tournament.t()) ::
          {:ok, Entry.t()}
          | {:error,
             :account_required
             | :registration_closed
             | :already_registered
             | :tournament_full
             | :not_found
             | Ecto.Changeset.t()
             | {:hook_rejected, term()}}
  def join_tournament(%User{} = user, %Tournament{} = tournament) do
    tournament = advance_lifecycle(tournament)

    cond do
      not Gamend.AccountRequired.allowed?(user, :tournaments) ->
        {:error, :account_required}

      tournament.state != TournamentState.registration() ->
        {:error, :registration_closed}

      get_entry(tournament.id, user.id) != nil ->
        {:error, :already_registered}

      tournament.max_entries != nil and count_entries(tournament.id) >= tournament.max_entries ->
        {:error, :tournament_full}

      true ->
        # The checks above are only cheap early refusals; the seat is the
        # rule. It is taken before the hook, which games charge the entry fee
        # in. With the hook first, a double tap would pass the checks twice
        # and be charged twice (one seat then failing `:already_registered`),
        # and a tournament that filled between the hook and the seat would
        # charge the player and answer `:tournament_full`. Seat first, the
        # second tap meets the first one's seat, and a refusal comes before
        # any charge.
        with {:ok, entry} <- claim_entry_seat(tournament, user),
             :ok <- run_register_hook(tournament, user, entry) do
          Gamend.Async.run(fn ->
            Gamend.Hooks.internal_call(:after_tournament_register, [user, tournament])
          end)

          broadcast_tournament(tournament, RealtimeEvent.tournament_updated())
          {:ok, entry}
        end
    end
  end

  # Outside any lock or transaction, with the seat held: the hook can take as
  # long as its timeout without holding the tournament (or, on SQLite, the
  # database's only writer).
  defp run_register_hook(tournament, user, entry) do
    case Gamend.Hooks.internal_call(:before_tournament_register, [user, tournament]) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        :ok = release_entry_seat(tournament, entry)
        {:error, {:hook_rejected, reason}}
    end
  end

  # Gives back the seat the hook refused: this call's entry only (by its id;
  # a withdrawal may already have taken it), and only while the tournament
  # is still taking registrations, read again row-locked as a withdrawal
  # does.
  #
  # The draw does not wait for a hook, so the tournament may have been drawn
  # while it ran, with the entry in a bracket. Deleting it then would leave a
  # match pointing at nothing, and keeping it would seat a player the game
  # refused; it forfeits instead (`forfeit_entry/2`), its opponent advancing
  # as against a withdrawal. A field of one that the draw finished keeps its
  # winner: there is nothing left to forfeit.
  defp release_entry_seat(tournament, %Entry{id: entry_id}) do
    Gamend.AfterCommit.transaction(fn ->
      case current_tournament(tournament.id, :share) do
        %Tournament{state: state}
        when state in [TournamentState.scheduled(), TournamentState.registration()] ->
          Repo.delete_all(from(e in Entry, where: e.id == ^entry_id))
          :released

        %Tournament{} = drawn ->
          {:drawn, drawn}

        nil ->
          :gone
      end
    end)
    |> case do
      {:ok, {:drawn, drawn}} -> forfeit_entry(drawn, entry_id)
      {:ok, _released_or_gone} -> :ok
    end
  end

  # The entry's open match goes to its opponent, marked `"withdrawn"`. With
  # no opponent yet (a later round waiting on its other feeder), the entry's
  # side is emptied instead, by the same conditional write a winner's
  # advance uses, and the bracket settles that side as a bye: now, if the
  # other side is settled already, or when its feeder resolves.
  defp forfeit_entry(%Tournament{state: TournamentState.running()} = tournament, entry_id) do
    open_match =
      from(m in Match,
        where:
          m.tournament_id == ^tournament.id and is_nil(m.resolved_at) and
            (m.a_entry_id == ^entry_id or m.b_entry_id == ^entry_id),
        order_by: [desc: m.round],
        limit: 1
      )
      |> Repo.one()

    case open_match do
      nil -> :ok
      %Match{} = match -> forfeit_match(tournament, match, entry_id)
    end
  end

  defp forfeit_entry(_finished_or_cancelled, _entry_id), do: :ok

  defp forfeit_match(tournament, match, entry_id) do
    {side, opponent} =
      if match.a_entry_id == entry_id,
        do: {:a_entry_id, match.b_entry_id},
        else: {:b_entry_id, match.a_entry_id}

    if opponent do
      case internal_resolve(tournament, match, opponent, %{"withdrawn" => true}) do
        {:ok, _resolved} -> :ok
        # Resolved meanwhile: if the entry won it, its next match is the one.
        {:error, :already_resolved} -> forfeit_entry(tournament, entry_id)
        {:error, _gone} -> :ok
      end
    else
      from(m in Match,
        where: m.id == ^match.id and field(m, ^side) == ^entry_id and is_nil(m.resolved_at)
      )
      |> Repo.compare_and_set(set: [{side, nil}, {:updated_at, DateTime.utc_now(:second)}])
      |> case do
        {:ok, unseated} ->
          {:ok, _} =
            from(e in Entry, where: e.id == ^entry_id)
            |> Repo.one()
            |> update_entry(%{state: EntryState.eliminated()})

          maybe_bye_resolve(tournament, unseated)

        # Resolved, or the opponent arrived, since it was read: try again.
        {:error, :precondition_failed} ->
          forfeit_entry(tournament, entry_id)
      end
    end
  end

  # The tournament is read again here, row-locked on Postgres: a draw, a
  # cancel or a delete waits for this seat, or this seat for them, so an entry
  # never lands in a drawn, cancelled or deleted tournament. Joins share the row
  # lock; the advisory lock is what keeps their count under `max_entries`.
  defp claim_entry_seat(tournament, user) do
    Lock.serialize(:tournament_join, tournament.id, fn ->
      case current_tournament(tournament.id, :share) do
        nil ->
          Repo.rollback(:not_found)

        %Tournament{state: TournamentState.registration()} = tournament ->
          if tournament.max_entries != nil and
               count_entries(tournament.id) >= tournament.max_entries do
            Repo.rollback(:tournament_full)
          end

          case insert_entry(tournament, user) do
            {:ok, entry} -> entry
            {:error, reason} -> Repo.rollback(reason)
          end

        %Tournament{} ->
          Repo.rollback(:registration_closed)
      end
    end)
  end

  defp current_tournament(tournament_id, mode) do
    from(t in Tournament, where: t.id == ^tournament_id)
    |> Repo.lock_rows(mode)
    |> Repo.one()
  end

  defp insert_entry(tournament, user) do
    %Entry{}
    |> Entry.changeset(%{tournament_id: tournament.id, leader_id: user.id})
    |> Repo.insert()
    |> case do
      {:error, %Ecto.Changeset{errors: errors} = changeset} ->
        if Keyword.has_key?(errors, :tournament_id),
          do: {:error, :already_registered},
          else: {:error, changeset}

      ok ->
        ok
    end
  end

  @doc """
  Withdraws `user`'s entry. Only before the draw; `before_tournament_leave` can
  veto, answered as `{:hook_rejected, reason}`.
  """
  @spec leave_tournament(User.t(), Tournament.t()) ::
          {:ok, Tournament.t()}
          | {:error, :not_registered | :already_drawn | :not_found | {:hook_rejected, term()}}
  def leave_tournament(%User{} = user, %Tournament{} = tournament) do
    tournament = advance_lifecycle(tournament)
    entry = get_entry(tournament.id, user.id)

    cond do
      entry == nil ->
        {:error, :not_registered}

      tournament.state not in [TournamentState.scheduled(), TournamentState.registration()] ->
        {:error, :already_drawn}

      true ->
        with :ok <- run_leave_hook(tournament, user),
             {:ok, :left} <- withdraw_entry(tournament.id, entry) do
          broadcast_tournament(tournament, RealtimeEvent.tournament_updated())
          {:ok, tournament}
        end
    end
  end

  defp run_leave_hook(tournament, user) do
    case Gamend.Hooks.internal_call(:before_tournament_leave, [user, tournament]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  # The state is read again with the delete, row-locked on Postgres as a join
  # is: a draw that has started holds the row, and its bracket keeps the entry.
  defp withdraw_entry(tournament_id, entry) do
    Gamend.AfterCommit.transaction(fn ->
      case current_tournament(tournament_id, :share) do
        %Tournament{state: state}
        when state in [TournamentState.scheduled(), TournamentState.registration()] ->
          delete_entry!(entry)

        nil ->
          Repo.rollback(:not_found)

        %Tournament{} ->
          Repo.rollback(:already_drawn)
      end
    end)
  end

  defp delete_entry!(entry) do
    case Repo.rescue_stale(:not_registered, fn -> Repo.delete(entry) end) do
      {:ok, _} -> :left
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @doc """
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
  def merge_user_entries(from_user_id, to_user_id)
      when is_binary(from_user_id) and is_binary(to_user_id) and from_user_id != to_user_id do
    from(e in Entry, where: e.leader_id == ^from_user_id, preload: [:tournament])
    |> Repo.all()
    |> Enum.count(fn %Entry{tournament: tournament} = entry ->
      moved? = move_entry(entry, to_user_id) == :moved
      if not moved?, do: drop_entry(tournament, entry)
      broadcast_tournament(tournament, RealtimeEvent.tournament_updated())
      moved?
    end)
  end

  # The unique index is the rule: an account that joined since it was read
  # keeps its own entry, as one read here would.
  defp move_entry(%Entry{} = entry, to_user_id) do
    if get_entry(entry.tournament_id, to_user_id) do
      :kept
    else
      Repo.rescue_stale(:gone, fn ->
        entry |> Entry.changeset(%{leader_id: to_user_id}) |> Repo.update()
      end)
      |> case do
        {:ok, _moved} -> :moved
        {:error, _taken_or_gone} -> :kept
      end
    end
  end

  # The account plays its own entry, so the guest's goes as a withdrawal
  # goes: deleted before the draw, forfeited after it (`forfeit_entry/2`),
  # never left in a running bracket for the guest's delete to empty a side
  # of.
  defp drop_entry(%Tournament{} = tournament, %Entry{} = entry) do
    case withdraw_entry(tournament.id, entry) do
      {:error, :already_drawn} ->
        case Repo.get(Tournament, tournament.id) do
          %Tournament{} = drawn -> forfeit_entry(drawn, entry.id)
          nil -> :ok
        end

      _left_or_gone ->
        :ok
    end
  end

  @spec get_entry(Ecto.UUID.t(), Ecto.UUID.t()) :: Entry.t() | nil
  def get_entry(tournament_id, leader_id) do
    Repo.get_by(Entry, tournament_id: tournament_id, leader_id: leader_id)
  end

  @doc """
  Entries for a tournament, oldest first (registration order = seed rank).

  Options: `:page`, `:page_size` (capped at 100), `:state`, plus

    * `:search` — filter by leader name (display name or username)
    * `:preload_leader` — preload the leader, for callers that render names
    * `:order` — `:bracket` groups drawn entries by bracket and seed instead

  """
  @spec list_entries(Ecto.UUID.t(), keyword()) :: [Entry.t()]
  def list_entries(tournament_id, opts \\ []) do
    tournament_id
    |> entries_query(opts)
    |> entries_order(Keyword.get(opts, :order))
    |> maybe_paginate(opts)
    |> Repo.all()
  end

  defp entries_query(tournament_id, opts) do
    from(e in Entry, as: :entry, where: e.tournament_id == ^tournament_id)
    |> maybe_where_state(Keyword.get(opts, :state))
    |> maybe_join_leader(opts)
  end

  # The leader join is only paid for when a caller needs names. A search
  # finds the leaders first (`Gamend.Query.filter_user_named/3`), so a cup of
  # a million entries is read by their ids rather than joined whole.
  defp maybe_join_leader(query, opts) do
    pattern = Repo.search_pattern(Keyword.get(opts, :search))

    query =
      if pattern, do: Gamend.Query.filter_user_named(query, :leader_id, pattern), else: query

    if Keyword.get(opts, :preload_leader, false) do
      query
      |> join(:inner, [entry: e], u in assoc(e, :leader), as: :leader)
      |> preload([leader: u], leader: u)
    else
      query
    end
  end

  # Entries drawn into brackets sort ahead of any that are not, on both adapters.
  defp entries_order(query, :bracket) do
    order_by(query, [entry: e],
      asc: fragment("coalesce(?, 2147483647)", e.bracket_index),
      asc: e.seed,
      asc: e.inserted_at
    )
  end

  defp entries_order(query, _order), do: order_by(query, [entry: e], asc: e.inserted_at)

  defp maybe_where_state(query, nil), do: query
  defp maybe_where_state(query, state), do: where(query, [row], row.state == ^state)

  # Pagination is opt-in: callers that pass no :page get the full list.
  defp maybe_paginate(query, opts) do
    case Keyword.get(opts, :page) do
      nil -> query
      _page -> Gamend.Query.page(query, opts)
    end
  end

  @doc "Counts entries. Accepts the same `:state` and `:search` options as the listing."
  @spec count_entries(Ecto.UUID.t(), keyword()) :: non_neg_integer()
  def count_entries(tournament_id, opts \\ []) do
    tournament_id
    |> entries_query(Keyword.delete(opts, :preload_leader))
    |> Repo.aggregate(:count)
  end

  # ── Lifecycle ─────────────────────────────────────────────────────────────

  @doc """
  Applies any due state transition to one tournament and returns the current
  row. Called lazily from API paths and periodically from `tick/0`.
  """
  @spec advance_lifecycle(Tournament.t(), DateTime.t()) :: Tournament.t()
  def advance_lifecycle(%Tournament{} = tournament, now \\ DateTime.utc_now()) do
    do_advance_lifecycle(tournament, now)
  end

  defp do_advance_lifecycle(%Tournament{} = tournament, now) do
    case tournament.state do
      TournamentState.scheduled() ->
        if past?(tournament.registration_opens_at, now),
          do: open_registration(tournament, now),
          else: tournament

      TournamentState.registration() ->
        # nil starts_at = manual start: wait for an admin/game to set it.
        if tournament.starts_at != nil and past?(tournament.starts_at, now),
          do: draw(tournament, now),
          else: tournament

      TournamentState.running() ->
        cond do
          all_brackets_decided?(tournament) ->
            finish_tournament(tournament)

          tournament.ends_at != nil and past?(tournament.ends_at, now) ->
            finish_tournament(tournament)

          true ->
            tournament
        end

      _terminal ->
        tournament
    end
  end

  defp open_registration(tournament, now) do
    case update_state(tournament, TournamentState.registration()) do
      {:ok, opened} ->
        defer(fn -> broadcast_tournament(opened, RealtimeEvent.tournament_updated()) end)
        do_advance_lifecycle(opened, now)

      # Moved since `tournament` was read: another caller opened it first, or
      # an admin cancelled it. Go on from the row as it is.
      {:error, :state_changed} ->
        case Repo.get(Tournament, tournament.id) do
          %Tournament{state: state} = current when state != tournament.state ->
            do_advance_lifecycle(current, now)

          _gone_or_same ->
            tournament
        end

      {:error, :not_found} ->
        tournament
    end
  end

  # nil registration_opens_at = registration opens as soon as the row exists
  defp past?(nil, _now), do: true
  defp past?(%DateTime{} = at, now), do: DateTime.compare(at, now) != :gt

  # A transition moves from the state it read: the tick opening registration
  # on a tournament an admin had just cancelled wrote over the cancel and
  # brought it back. Moved since, it answers `:state_changed`. A cancel moves
  # from any state (`any_state: true`).
  defp update_state(%Tournament{id: id} = tournament, state, opts \\ []) do
    current = from(t in Tournament, where: t.id == ^id)

    current
    |> then(fn query ->
      if opts[:any_state], do: query, else: where(query, [t], t.state == ^tournament.state)
    end)
    |> Repo.compare_and_set(set: [state: state, updated_at: DateTime.utc_now(:second)])
    |> case do
      {:ok, updated} ->
        {:ok, updated}

      {:error, :precondition_failed} ->
        if Repo.exists?(current), do: {:error, :state_changed}, else: {:error, :not_found}
    end
    |> tap_bump_tournament()
  end

  @doc """
  Periodic driver, called by `Gamend.Tournaments.Ticker`. Runs every
  transition, match-ready firing, deadline_at sweep, and recurrence spawn that is
  due. Serialized cluster-wide so hooks fire once.
  """
  @spec tick(DateTime.t()) :: :ok
  def tick(now \\ DateTime.utc_now()) do
    # Once cluster-wide, but not one transaction: each tournament's draw and
    # sweep commits on its own, so a tick with many due never holds the
    # database (on SQLite, its only write lock) for all of them at once.
    Gamend.Lock.exclusive(:tournaments_tick, @global, fn ->
      from(t in Tournament,
        where:
          t.state in ^[
            TournamentState.scheduled(),
            TournamentState.registration(),
            TournamentState.running()
          ]
      )
      |> Repo.all()
      |> Enum.each(fn tournament ->
        tournament = advance_lifecycle(tournament, now)

        if tournament.state == TournamentState.running() do
          fire_due_readies(tournament, now)
          sweep_deadlines(tournament, now)
        end
      end)

      spawn_missed_recurrences(now)
    end)

    :ok
  end

  # ── Draw ──────────────────────────────────────────────────────────────────

  defp draw(%Tournament{} = tournament, now) do
    Gamend.Lock.serialize(:tournament_draw, tournament.id, fn ->
      # Re-read inside the lock: a concurrent caller must not draw twice. The
      # row lock makes a join or a withdrawal in flight finish first, so the
      # entries read below are the final field.
      case current_tournament(tournament.id, :update) do
        %Tournament{state: TournamentState.registration()} = tournament ->
          {:ok, tournament} = Gamend.AfterCommit.transaction(fn -> do_draw(tournament, now) end)
          after_draw(tournament, now)
          tournament

        other ->
          other || tournament
      end
    end)
    |> case do
      {:ok, %Tournament{} = t} -> t
      _ -> Repo.get(Tournament, tournament.id) || tournament
    end
  end

  defp do_draw(tournament, now) do
    entries =
      from(e in Entry,
        where: e.tournament_id == ^tournament.id and e.state == ^EntryState.registered(),
        order_by: [asc: e.inserted_at, asc: e.id]
      )
      |> Repo.all()

    if length(entries) < 2 do
      # Nothing to play: a lone entry wins uncontested, an empty field just ends.
      Enum.each(entries, fn entry -> update_entry(entry, %{state: EntryState.winner()}) end)
      {:ok, tournament} = update_state(tournament, TournamentState.finished())
      tournament
    else
      entries
      |> Enum.chunk_every(tournament.bracket_size)
      |> Enum.with_index()
      |> Enum.each(fn {chunk, bracket_index} ->
        draw_bracket(tournament, chunk, bracket_index, now)
      end)

      {:ok, tournament} = update_state(tournament, TournamentState.running())
      tournament
    end
  end

  defp draw_bracket(tournament, chunk, bracket_index, _now) do
    size = bracket_size_for(length(chunk), tournament.bracket_size)
    order = standard_seed_order(size)

    {:ok, _} =
      %Bracket{}
      |> Bracket.changeset(%{tournament_id: tournament.id, index: bracket_index, size: size})
      |> Repo.insert()

    # Registration order is seed rank; `order` maps rank to slot.
    chunk
    |> Enum.with_index()
    |> Enum.each(fn {entry, rank} ->
      slot = Enum.find_index(order, &(&1 == rank + 1))
      update_entry(entry, %{seed: slot, bracket_index: bracket_index, state: EntryState.active()})
    end)

    occupant = fn slot ->
      case Enum.at(order, slot) do
        nil -> nil
        rank -> Enum.at(chunk, rank - 1)
      end
    end

    for round <- 1..bracket_rounds(size), slot <- 0..(round_matches(size, round) - 1) do
      {a, b} = if round == 1, do: {occupant.(2 * slot), occupant.(2 * slot + 1)}, else: {nil, nil}

      {:ok, _} =
        %Match{}
        |> Match.changeset(%{
          tournament_id: tournament.id,
          bracket_index: bracket_index,
          round: round,
          slot: slot,
          a_entry_id: a && a.id,
          b_entry_id: b && b.id,
          deadline_at: round_deadline(tournament, round)
        })
        |> Repo.insert()
    end
  end

  defp after_draw(%Tournament{state: TournamentState.running()} = tournament, now) do
    # Deferred, like every other effect in this module.
    #
    # `draw/2` calls this from inside `Lock.serialize(:tournament_draw, ...)`,
    # and this was the one broadcast that skipped `defer/1` — whose whole
    # purpose, per the note at the top of the module, is that observers never
    # see uncommitted state. A subscriber that re-read on this event got the
    # pre-commit snapshot on Postgres (still `registration`, no brackets), or
    # contended for the writer this very transaction was holding on SQLite.
    defer(fn -> broadcast_tournament(tournament, RealtimeEvent.tournament_updated()) end)

    from(m in Match, where: m.tournament_id == ^tournament.id and m.round == 1)
    |> Repo.all()
    |> Enum.each(fn match ->
      resolve_round1_bye(tournament, match)
    end)

    fire_due_readies(tournament, now)
  end

  defp after_draw(%Tournament{state: TournamentState.finished()} = tournament, _now) do
    do_finish_side_effects(tournament)
  end

  defp after_draw(_tournament, _now), do: :ok

  defp resolve_round1_bye(tournament, match) do
    case {match.a_entry_id, match.b_entry_id} do
      {nil, nil} -> internal_resolve(tournament, match, :no_winner, %{"bye" => true})
      {a, nil} -> internal_resolve(tournament, match, a, %{"bye" => true})
      {nil, b} -> internal_resolve(tournament, match, b, %{"bye" => true})
      _ -> :ok
    end
  end

  @doc "Unix-independent deadline_at for `round`, anchored to `starts_at`."
  @spec round_deadline(Tournament.t(), pos_integer()) :: DateTime.t()
  def round_deadline(%Tournament{} = tournament, round) do
    DateTime.add(tournament.starts_at, round * tournament.round_window_sec, :second)
  end

  @doc """
  When `tournament` stops playing: its `ends_at`, else its last round's
  deadline (`round_deadline/2`, `bracket_rounds/1` of its bracket size).
  nil with no start or no bracket size.
  """
  @spec play_ends_at(Tournament.t()) :: DateTime.t() | nil
  def play_ends_at(%Tournament{ends_at: %DateTime{} = ends_at}), do: ends_at

  def play_ends_at(%Tournament{starts_at: %DateTime{}, bracket_size: size} = tournament)
      when is_integer(size) and size >= 2,
      do: round_deadline(tournament, bracket_rounds(size))

  def play_ends_at(_tournament), do: nil

  @doc "When `round` becomes playable (its window start)."
  @spec round_opens_at(Tournament.t(), pos_integer()) :: DateTime.t()
  def round_opens_at(%Tournament{} = tournament, round) do
    DateTime.add(tournament.starts_at, (round - 1) * tournament.round_window_sec, :second)
  end

  # ── Match readiness ───────────────────────────────────────────────────────

  defp fire_due_readies(tournament, now) do
    from(m in Match,
      where:
        m.tournament_id == ^tournament.id and is_nil(m.resolved_at) and is_nil(m.ready_at) and
          not is_nil(m.a_entry_id) and not is_nil(m.b_entry_id)
    )
    |> Repo.all()
    |> Enum.each(&maybe_fire_ready(tournament, &1, now))
  end

  defp maybe_fire_ready(tournament, match, now) do
    window_open? = DateTime.compare(round_opens_at(tournament, match.round), now) != :gt

    if window_open? and match.ready_at == nil and match.resolved_at == nil and
         match.a_entry_id != nil and match.b_entry_id != nil do
      case match |> Match.changeset(%{ready_at: now}) |> Repo.update() do
        {:ok, match} -> dispatch_ready(tournament, match)
        _error -> :ok
      end
    end

    :ok
  end

  defp dispatch_ready(tournament, match) do
    payload = match_payload(tournament, match)

    defer(fn ->
      Gamend.Async.run(fn ->
        Gamend.Hooks.internal_call(:tournament_match_ready, [payload])
      end)

      broadcast_match(tournament, match, RealtimeEvent.tournament_match_ready())
    end)
  end

  # ── Resolution ────────────────────────────────────────────────────────────

  @doc """
  Records the verdict for a match: the winning entry's id, or `:no_winner`
  (double forfeit — the next round's seat stays empty and cascades as a bye).

  First write wins; anything later returns `{:error, :already_resolved}`. The
  `before_tournament_result` pipeline can veto, leaving the match open: its
  reason comes back as `{:hook_rejected, reason}`.
  """
  @spec resolve_match(Ecto.UUID.t(), Ecto.UUID.t() | :no_winner) ::
          {:ok, Match.t()}
          | {:error, :not_found | :already_resolved | :invalid_winner | {:hook_rejected, term()}}
  def resolve_match(match_id, winner) when is_binary(match_id) do
    with %Match{} = match <- Repo.get(Match, match_id) || {:error, :not_found},
         %Tournament{} = tournament <- Repo.get(Tournament, match.tournament_id),
         :ok <- validate_resolution(match, winner),
         :ok <- run_result_hook(tournament, match, winner) do
      internal_resolve(tournament, match, winner, %{})
    else
      {:error, _} = err -> err
      nil -> {:error, :not_found}
    end
  end

  defp run_result_hook(tournament, match, winner) do
    case Gamend.Hooks.internal_call(:before_tournament_result, [
           match_payload(tournament, match),
           winner
         ]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  defp validate_resolution(%Match{resolved_at: %DateTime{}}, _winner),
    do: {:error, :already_resolved}

  defp validate_resolution(_match, :no_winner), do: :ok

  defp validate_resolution(%Match{} = match, winner) when is_binary(winner) do
    if winner in Enum.filter([match.a_entry_id, match.b_entry_id], &is_binary/1),
      do: :ok,
      else: {:error, :invalid_winner}
  end

  defp validate_resolution(_match, _winner), do: {:error, :invalid_winner}

  # Writes the verdict and advances the bracket. Serialized per match so a
  # concurrent resolve can't double-write; re-reads inside the lock.
  defp internal_resolve(tournament, match, winner, extra_metadata) do
    Gamend.Lock.serialize(:tournament_match, match.id, fn ->
      case Repo.get(Match, match.id) do
        %Match{resolved_at: nil} = match -> do_resolve(tournament, match, winner, extra_metadata)
        %Match{} -> {:error, :already_resolved}
        nil -> {:error, :not_found}
      end
    end)
    |> case do
      {:ok, inner} -> inner
      {:error, reason} -> {:error, reason}
    end
  end

  defp do_resolve(tournament, match, winner, extra_metadata) do
    winner_id = if winner == :no_winner, do: nil, else: winner
    now = DateTime.utc_now()

    {:ok, match} =
      Gamend.AfterCommit.transaction(fn ->
        {:ok, match} =
          match
          |> Match.changeset(%{
            winner_entry_id: winner_id,
            resolved_at: now,
            metadata: Map.merge(match.metadata || %{}, extra_metadata)
          })
          |> Repo.update()

        update_resolved_entries(tournament, match)
        advance_winner(tournament, match)
        match
      end)

    defer(fn ->
      unless extra_metadata["bye"] do
        payload = match_payload(tournament, match)

        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_tournament_match_resolved, [payload])
          report_winner_quest_event(payload)
        end)
      end

      broadcast_match(tournament, match, RealtimeEvent.tournament_match_resolved())

      # Champion decided / brackets emptied out? Close the tournament.
      _ = advance_lifecycle(tournament)
    end)

    {:ok, match}
  end

  defp update_resolved_entries(tournament, match) do
    final_round? = final_round?(tournament, match)

    for entry_id <- [match.a_entry_id, match.b_entry_id], entry_id != nil do
      entry = Repo.get(Entry, entry_id)

      cond do
        entry == nil ->
          :ok

        entry.id == match.winner_entry_id ->
          update_entry(entry, %{
            wins: entry.wins + 1,
            state: if(final_round?, do: EntryState.winner(), else: entry.state)
          })

        true ->
          update_entry(entry, %{state: EntryState.eliminated()})
      end
    end
  end

  # The two feeders of a match resolve under their own locks, so both can
  # write their side of it at once. The bye check below must see the other
  # side as committed, never as this transaction first read it: deciding from
  # a struct read before the other feeder's commit saw its side empty and its
  # feeder resolved, and handed this side a bye over a winner already seated.
  # The seat is written by one conditional UPDATE, and the row it answers is
  # the one the database holds after any write it waited for.
  defp advance_winner(tournament, match) do
    unless final_round?(tournament, match) do
      side = if rem(match.slot, 2) == 0, do: :a_entry_id, else: :b_entry_id

      next_id =
        Repo.one(
          from(m in Match,
            where:
              m.tournament_id == ^match.tournament_id and m.bracket_index == ^match.bracket_index and
                m.round == ^(match.round + 1) and m.slot == ^div(match.slot, 2),
            select: m.id
          )
        )

      if next_id, do: seat_winner(tournament, next_id, side, match.winner_entry_id)
    end

    :ok
  end

  # The next match's lock before its row, as everything else that writes a
  # match takes them. A bye resolves the match right here, which takes that
  # lock: with the row already held, a metadata write or a deadline holding the
  # lock and waiting for the row deadlocked with it. Locks only ever go from a
  # round to the next one.
  defp seat_winner(tournament, next_id, side, winner_entry_id) do
    Gamend.Lock.serialize(:tournament_match, next_id, fn ->
      from(m in Match, where: m.id == ^next_id and is_nil(m.resolved_at))
      |> Repo.compare_and_set(
        set: [{side, winner_entry_id}, {:updated_at, DateTime.utc_now(:second)}]
      )
      |> case do
        {:ok, next} -> maybe_bye_resolve(tournament, next)
        # Settled already, or gone with its tournament.
        {:error, :precondition_failed} -> :ok
      end
    end)
  end

  # A nil side is settled when its feeder match is resolved (round-1 nil sides
  # are settled by definition). One settled-nil side = bye; two = cascade.
  defp maybe_bye_resolve(tournament, match) do
    a_settled = match.a_entry_id != nil or feeder_resolved?(match, 0)
    b_settled = match.b_entry_id != nil or feeder_resolved?(match, 1)

    if a_settled and b_settled do
      case {match.a_entry_id, match.b_entry_id} do
        {nil, nil} ->
          internal_resolve(tournament, match, :no_winner, %{"bye" => true})

        {a, nil} ->
          internal_resolve(tournament, match, a, %{"bye" => true})

        {nil, b} ->
          internal_resolve(tournament, match, b, %{"bye" => true})

        _both ->
          maybe_fire_ready(tournament, match, DateTime.utc_now())
      end
    end

    :ok
  end

  defp feeder_resolved?(%Match{round: 1}, _side), do: true

  defp feeder_resolved?(match, side) do
    feeder =
      Repo.get_by(Match,
        tournament_id: match.tournament_id,
        bracket_index: match.bracket_index,
        round: match.round - 1,
        slot: 2 * match.slot + side
      )

    feeder != nil and feeder.resolved_at != nil
  end

  defp final_round?(tournament, match) do
    case Repo.get_by(Bracket, tournament_id: tournament.id, index: match.bracket_index) do
      nil -> false
      bracket -> match.round >= bracket_rounds(bracket.size)
    end
  end

  @doc """
  Deep-merges `map` into the match's metadata (game scratch space).

  Serialized per match and merged recursively so concurrent writers touching
  different nested keys (e.g. each player's run under `"runs"`) never clobber
  each other.
  """
  @spec update_match_metadata(Ecto.UUID.t(), map()) :: {:ok, Match.t()} | {:error, term()}
  def update_match_metadata(match_id, map) when is_binary(match_id) and is_map(map) do
    Gamend.Lock.serialize(:tournament_match, match_id, fn ->
      case Repo.get(Match, match_id) do
        nil ->
          {:error, :not_found}

        match ->
          match
          |> Match.changeset(%{metadata: deep_merge(match.metadata || %{}, map)})
          |> Repo.update()
      end
    end)
    |> case do
      {:ok, inner} -> inner
      {:error, reason} -> {:error, reason}
    end
  end

  defp deep_merge(left, right) when is_map(left) and is_map(right) do
    Map.merge(left, right, fn _key, l, r -> deep_merge(l, r) end)
  end

  defp deep_merge(_left, right), do: right

  # ── Deadlines ─────────────────────────────────────────────────────────────

  # Two-phase: first tick past the deadline_at fires tournament_match_expired
  # (the game adjudicates); a later tick applies deadline_policy if the match
  # is still open.
  defp sweep_deadlines(tournament, now) do
    from(m in Match,
      where: m.tournament_id == ^tournament.id and is_nil(m.resolved_at) and m.deadline_at < ^now
    )
    |> Repo.all()
    |> Enum.each(&sweep_deadline_match(tournament, &1, now))
  end

  defp sweep_deadline_match(tournament, match, now) do
    cond do
      match.expired_at == nil -> mark_expired(tournament, match, now)
      DateTime.compare(match.expired_at, now) == :lt -> apply_deadline_policy(tournament, match)
      true -> :ok
    end
  end

  defp mark_expired(tournament, match, now) do
    case match |> Match.changeset(%{expired_at: now}) |> Repo.update() do
      {:ok, match} ->
        payload = match_payload(tournament, match)

        defer(fn ->
          Gamend.Async.run(fn ->
            Gamend.Hooks.internal_call(:tournament_match_expired, [payload])
          end)
        end)

      _ ->
        :ok
    end
  end

  defp apply_deadline_policy(tournament, match) do
    present = Enum.filter([match.a_entry_id, match.b_entry_id], & &1)

    verdict =
      case {tournament.deadline_policy, present} do
        {_policy, []} -> :no_winner
        {DeadlinePolicy.forfeit_both(), _} -> :no_winner
        {"advance_first_slot", [first | _]} -> first
        {"random", present} -> Enum.random(present)
      end

    internal_resolve(tournament, match, verdict, %{"deadline_policy" => true})
  end

  # ── Finish & standings ────────────────────────────────────────────────────

  defp all_brackets_decided?(tournament) do
    open =
      from(m in Match, where: m.tournament_id == ^tournament.id and is_nil(m.resolved_at))
      |> Repo.aggregate(:count)

    brackets =
      from(b in Bracket, where: b.tournament_id == ^tournament.id) |> Repo.aggregate(:count)

    brackets > 0 and open == 0
  end

  # A compare-and-set, so the finish effects run exactly once.
  #
  # `update_state/2` is an unconditional `UPDATE ... WHERE id = ?`, and the
  # guard above matches the *in-memory* struct — while `advance_lifecycle/2`
  # runs from the public `GET /tournaments/:id` as well as from the ticker. Two
  # concurrent page loads of a just-decided tournament therefore both saw
  # "running", both wrote "finished", and both ran the effects: the completion
  # hook fired twice (games pay prizes there) and two next occurrences were
  # spawned, because neither transaction could see the other's row yet.
  defp finish_tournament(%Tournament{state: TournamentState.running()} = tournament) do
    query =
      from(t in Tournament,
        where: t.id == ^tournament.id and t.state == ^TournamentState.running()
      )

    now = DateTime.utc_now(:second)

    case Repo.update_all(query, set: [state: TournamentState.finished(), updated_at: now]) do
      {1, _} ->
        tap_bump_tournament({:ok, tournament})
        finished = %{tournament | state: TournamentState.finished()}
        do_finish_side_effects(finished)
        finished

      _already_finished_by_someone_else ->
        %{tournament | state: TournamentState.finished()}
    end
  end

  defp finish_tournament(tournament), do: tournament

  defp do_finish_side_effects(tournament) do
    defer(fn ->
      standings = standings(tournament)

      Gamend.Async.run(fn ->
        Gamend.Hooks.internal_call(:after_tournament_finished, [tournament, standings])
      end)

      broadcast_tournament(tournament, RealtimeEvent.tournament_finished())
      spawn_next_occurrence(tournament)
    end)
  end

  @doc "Final (or current) placements: champions first, then by wins."
  @spec standings(Tournament.t()) :: map()
  def standings(%Tournament{} = tournament) do
    entries =
      list_entries(tournament.id)
      |> Enum.sort_by(fn e -> {if(e.state == EntryState.winner(), do: 0, else: 1), -e.wins} end)

    %{
      champions: Enum.filter(entries, &(&1.state == "winner")),
      entries:
        entries
        |> Enum.with_index(1)
        |> Enum.map(fn {e, placement} ->
          %{
            entry_id: e.id,
            leader_id: e.leader_id,
            wins: e.wins,
            state: e.state,
            bracket_index: e.bracket_index,
            placement: placement
          }
        end)
    }
  end

  # ── Recurrence ────────────────────────────────────────────────────────────

  # Next occurrence: same slug/config, windows shifted to the next cron
  # occurrence of starts_at after now, the cron read on the server's clock
  # (`Gamend.Clock`).
  defp spawn_next_occurrence(%Tournament{recur: recur} = tournament)
       when is_binary(recur) and recur != "" do
    with {:ok, cron} <- CronParser.parse(recur),
         false <- future_occurrence_exists?(tournament),
         {:ok, next_naive} <-
           CronScheduler.get_next_run_date(cron, DateTime.to_naive(Clock.local())) do
      next_starts = next_naive |> Clock.to_utc() |> DateTime.truncate(:second)

      reg_lead =
        case tournament.registration_opens_at do
          nil -> nil
          reg -> DateTime.diff(tournament.starts_at, reg, :second)
        end

      span =
        case tournament.ends_at do
          nil -> nil
          ends -> DateTime.diff(ends, tournament.starts_at, :second)
        end

      attrs = %{
        slug: tournament.slug,
        title: tournament.title,
        description: tournament.description,
        state: TournamentState.scheduled(),
        registration_opens_at: reg_lead && DateTime.add(next_starts, -reg_lead, :second),
        starts_at: next_starts,
        ends_at: span && DateTime.add(next_starts, span, :second),
        recur: tournament.recur,
        max_entries: tournament.max_entries,
        team_size: tournament.team_size,
        bracket_size: tournament.bracket_size,
        round_window_sec: tournament.round_window_sec,
        deadline_policy: tournament.deadline_policy,
        metadata: tournament.metadata
      }

      case create_tournament(attrs) do
        {:ok, next} ->
          Logger.info("tournaments: spawned #{next.slug} occurrence starts_at=#{next.starts_at}")
          {:ok, next}

        {:error, reason} ->
          Logger.warning(
            "tournaments: failed to spawn #{tournament.slug} next: #{inspect(reason)}"
          )

          :ok
      end
    else
      _ -> :ok
    end
  end

  defp spawn_next_occurrence(_tournament), do: :ok

  defp future_occurrence_exists?(tournament) do
    from(t in Tournament,
      where:
        t.slug == ^tournament.slug and t.id != ^tournament.id and
          t.state in ^[
            TournamentState.scheduled(),
            TournamentState.registration(),
            TournamentState.running()
          ]
    )
    |> Repo.exists?()
  end

  # Safety net: a recurring slug whose latest occurrence is terminal (e.g. the
  # finish-time spawn failed or the node died) still gets its next occurrence.
  defp spawn_missed_recurrences(_now) do
    from(t in Tournament,
      where:
        not is_nil(t.recur) and t.recur != "" and
          t.state in ^[TournamentState.finished(), TournamentState.cancelled()]
    )
    |> Repo.all()
    |> Enum.group_by(& &1.slug)
    |> Enum.each(fn {_slug, occurrences} ->
      latest =
        occurrences
        |> Enum.sort_by(&{DateTime.to_unix(&1.starts_at), &1.id}, :desc)
        |> hd()

      unless future_occurrence_exists?(latest), do: spawn_next_occurrence(latest)
    end)
  end

  @doc """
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
  def stats do
    %{
      tournaments: count_by_state(Tournament),
      entries: count_by_state(Entry),
      matches: match_stats()
    }
  end

  defp count_by_state(schema) do
    from(row in schema, group_by: row.state, select: {row.state, count(row.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp match_stats do
    open_query = from(m in Match, where: is_nil(m.resolved_at))

    %{
      total: Repo.aggregate(Match, :count),
      open: Repo.aggregate(open_query, :count),
      overdue:
        open_query
        |> where([m], m.deadline_at < ^DateTime.utc_now())
        |> Repo.aggregate(:count)
    }
  end

  # ── Queries for API/admin ─────────────────────────────────────────────────

  @spec get_match(Ecto.UUID.t()) :: Match.t() | nil
  def get_match(match_id) when is_binary(match_id), do: Repo.get(Match, match_id)

  @doc "Brackets for a tournament. Options: `:page`, `:page_size`."
  @spec list_brackets(Ecto.UUID.t(), keyword()) :: [Bracket.t()]
  def list_brackets(tournament_id, opts \\ []) do
    from(b in Bracket, where: b.tournament_id == ^tournament_id, order_by: [asc: b.index])
    |> maybe_paginate(opts)
    |> Repo.all()
  end

  @spec count_brackets(Ecto.UUID.t()) :: non_neg_integer()
  def count_brackets(tournament_id) do
    from(b in Bracket, where: b.tournament_id == ^tournament_id) |> Repo.aggregate(:count)
  end

  @spec get_bracket(Ecto.UUID.t(), integer()) :: Bracket.t() | nil
  def get_bracket(tournament_id, index) when is_integer(index) do
    Repo.get_by(Bracket, tournament_id: tournament_id, index: index)
  end

  @doc """
  Matches for a tournament, bracket-major order.

  Options: `:bracket_index` (single bracket), `:bracket_indexes` (several).
  """
  @spec list_matches(Ecto.UUID.t(), keyword()) :: [Match.t()]
  def list_matches(tournament_id, opts \\ []) do
    from(m in Match,
      where: m.tournament_id == ^tournament_id,
      order_by: [asc: m.bracket_index, asc: m.round, asc: m.slot]
    )
    |> maybe_where_bracket(Keyword.get(opts, :bracket_index))
    |> maybe_where_brackets(Keyword.get(opts, :bracket_indexes))
    |> Repo.all()
  end

  defp maybe_where_bracket(query, nil), do: query
  defp maybe_where_bracket(query, index), do: where(query, [m], m.bracket_index == ^index)

  defp maybe_where_brackets(query, nil), do: query
  defp maybe_where_brackets(query, []), do: where(query, [m], false)
  defp maybe_where_brackets(query, idx), do: where(query, [m], m.bracket_index in ^idx)

  @doc "Entries by id, for rendering a bracket without loading the whole field."
  @spec entries_by_id(Ecto.UUID.t(), [Ecto.UUID.t()]) :: %{Ecto.UUID.t() => Entry.t()}
  def entries_by_id(_tournament_id, []), do: %{}

  def entries_by_id(tournament_id, entry_ids) do
    from(e in Entry,
      where: e.tournament_id == ^tournament_id and e.id in ^entry_ids,
      preload: [:leader]
    )
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end

  @doc "The caller's current unresolved match (their entry filled in a slot), if any."
  @spec my_match(Tournament.t(), Ecto.UUID.t()) :: Match.t() | nil
  def my_match(%Tournament{} = tournament, user_id) when is_binary(user_id) do
    case get_entry(tournament.id, user_id) do
      nil ->
        nil

      entry ->
        from(m in Match,
          where:
            m.tournament_id == ^tournament.id and is_nil(m.resolved_at) and
              (m.a_entry_id == ^entry.id or m.b_entry_id == ^entry.id),
          order_by: [asc: m.round],
          limit: 1
        )
        |> Repo.one()
    end
  end

  # ── Pure bracket math (ported from a downstream game's tournament mode) ───────────

  @doc "Rounds needed to win a bracket of `size` slots (2→1, 4→2, 8→3)."
  @spec bracket_rounds(pos_integer()) :: pos_integer()
  def bracket_rounds(size) when is_integer(size) and size >= 2,
    do: trunc(:math.log2(size))

  @doc "Matches in `round` of a bracket of `size` slots."
  @spec round_matches(pos_integer(), pos_integer()) :: pos_integer()
  def round_matches(size, round), do: div(size, 1 <<< round)

  @doc "The match a slot reaches in `round` (standard folding)."
  @spec match_index(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def match_index(slot, round) when is_integer(slot) and is_integer(round),
    do: div(slot, 1 <<< round)

  @doc "Smallest power of two seating `n` entries, min 2, capped at `max`."
  @spec bracket_size_for(pos_integer(), pos_integer()) :: pos_integer()
  def bracket_size_for(n, max) when is_integer(n) and is_integer(max) do
    size = max(2, next_pow2(n))
    min(size, max)
  end

  defp next_pow2(n), do: 1 <<< ceil(:math.log2(max(n, 2)))

  @doc """
  Standard single-elimination seeding order for a power-of-two `size`:
  slot `i` holds this seed rank (1-based); top seeds are spread apart.
  """
  @spec standard_seed_order(pos_integer()) :: [pos_integer()]
  def standard_seed_order(1), do: [1]

  def standard_seed_order(size) when is_integer(size) and size > 1 do
    div(size, 2)
    |> standard_seed_order()
    |> Enum.flat_map(fn s -> [s, size + 1 - s] end)
  end

  # ── Payloads & broadcasts ─────────────────────────────────────────────────

  @doc "The match struct with tournament and both entries preloaded (hook payload)."
  @spec match_payload(Tournament.t(), Match.t()) :: Match.t()
  def match_payload(tournament, match) do
    %{match | tournament: tournament}
    |> Repo.preload([:a_entry, :b_entry])
  end

  defp report_winner_quest_event(%Match{winner_entry_id: nil}), do: :ok

  defp report_winner_quest_event(%Match{} = match) do
    winner = Enum.find([match.a_entry, match.b_entry], &(&1 && &1.id == match.winner_entry_id))

    if winner do
      Gamend.Quests.report_event(winner.leader_id, "match_won", 1, %{
        "tournament_id" => match.tournament_id
      })
    end

    :ok
  end

  @doc "Subscribe to one tournament's changes, as its watchers get them (see the moduledoc)."
  @spec subscribe_tournament(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_tournament(tournament_id) when is_binary(tournament_id),
    do: Phoenix.PubSub.subscribe(Gamend.PubSub, tournament_topic(tournament_id))

  defp tournament_topic(tournament_id), do: "tournament:#{tournament_id}"

  defp tournament_ref(tournament),
    do: %{tournament_id: tournament.id, slug: tournament.slug, state: tournament.state}

  # Read when it is sent: registration opening is a join a player, and every
  # watcher would be sent each of them.
  defp broadcast_changed(tournament_id) do
    Gamend.Coalesce.run({:tournament, tournament_id}, fn ->
      with %Tournament{} = tournament <- Repo.get(Tournament, tournament_id) do
        payload = Map.put(tournament_ref(tournament), :entry_count, count_entries(tournament_id))

        Gamend.Broadcast.publish(
          tournament_topic(tournament_id),
          {:tournament_changed, payload}
        )
      end
    end)
  end

  defp broadcast_tournament(tournament, event) do
    broadcast_changed(tournament.id)
    payload = tournament_ref(tournament)

    for %Entry{leader_id: leader_id} <- list_entries(tournament.id) do
      broadcast_user(leader_id, event, payload)
    end

    :ok
  end

  defp broadcast_match(tournament, match, event) do
    payload = %{
      tournament_id: tournament.id,
      slug: tournament.slug,
      match_id: match.id,
      round: match.round,
      deadline_at: match.deadline_at,
      winner_entry_id: match.winner_entry_id
    }

    if event == RealtimeEvent.tournament_match_resolved(),
      do:
        Gamend.Broadcast.publish(
          tournament_topic(tournament.id),
          {:tournament_match_resolved, payload}
        )

    for entry_id <- [match.a_entry_id, match.b_entry_id], entry_id != nil do
      case Repo.get(Entry, entry_id) do
        %Entry{leader_id: leader_id} -> broadcast_user(leader_id, event, payload)
        nil -> :ok
      end
    end

    :ok
  end

  defp broadcast_user(user_id, event, payload) do
    Gamend.Broadcast.publish(
      "tournaments:user:#{user_id}",
      {:tournament_event, event, payload}
    )
  end

  defp update_entry(entry, attrs) do
    {:ok, _} = entry |> Entry.changeset(attrs) |> Repo.update()
  end
end
