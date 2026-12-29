defmodule Gamend.Quests do
  @moduledoc """
  Event-driven quest/progression engine.

  One engine, three independent dimensions: a **reset** cycle (never / daily /
  weekly / monthly / every N days / repeat-on-claim), an optional **window**
  (`starts_at`/`ends_at`), and an optional **prerequisite**
  (`prerequisite_quest_key`). Any combination works — a biweekly quest inside
  a seasonal window that also requires an earlier quest is just those three
  fields set. Rewards pay into `Gamend.Economy` / `Gamend.Inventory`
  exactly once. `category` is a free-form label for your UI only.

  ## Reporting progress (server-side / hooks)

      Quests.report_event(user_id, "enemy_killed", 1, %{"map" => "desert"})

  Every **active** quest with an objective on `"enemy_killed"` (whose `params`
  all match the meta) advances; a quest completes when every objective meets
  its target. There is deliberately **no public endpoint** for this — clients
  cannot advance their own quests. Core wires common events; games call it
  from their hooks for custom events.

  The one exception is a code the server issued: a `code_only` quest is
  finished and paid by `redeem_code/2`.

  ## Claiming

      {:ok, %{progress: progress, rewards: rewards}} = Quests.claim(user_id, "daily_win_3")

  Claiming is gated by an atomic `completed → claimed` status transition, so a
  double-tap or a concurrent claim can't double-pay. Rewards are granted after
  the transition with a per-entry idempotency key (`"quest:<progress_id>:<i>"`,
  or `"quest:<progress_id>:<claim_count>:<i>"` once a `repeat` quest has been
  claimed before — the row alone would dedupe its own second payout),
  so a crashed or retried grant can't double-apply either; rows that claimed
  but never finished granting are healed by `recover_pending_rewards/1`.
  Quests with `auto_claim` grant immediately on completion (skipping the
  `before_quest_claim` hook — there is no player request to veto).

  **A finished run never expires.** A completed row waits for its claim
  whatever period it finished in: `claim/2` pays the oldest one first, the list
  shows that one until it is claimed and then the next, and the retention
  prune keeps completed rows. A daily finished three days running and never
  claimed is three claims, one after another.

  ## Resets

  `period_key` is derived from **the server's clock** (`Gamend.Clock`, UTC
  unless `GAMEND_CLOCK_TIME_ZONE` names a zone) by the quest's reset (daily →
  `"2026-07-22"`, weekly → `"2026-W30"`, monthly → `"2026-07"`, interval →
  `"I14-1436"`, never → `"static"`). A new period simply means a new progress
  row on the next reported event — nothing needs to fire at midnight, and
  state resolves correctly even if no job ever runs.

  `repeat` is the exception: it has no clock at all. The row is re-armed the
  moment its reward is paid, so the quest is available again immediately and
  as often as the player can finish it — for an endless objective, a calendar
  reset would cap the payout at once per period. It reuses `"static"` as its
  period and counts claims on the row instead (see `claim_count`).

  A `repeat` row also **banks**: it keeps counting while it waits for its
  claim (its objective counts pass the target), and each target's worth is
  one claim. A claim takes one run's worth off every objective; the row stays
  completed while another run is left, so the next claim is ready at once.

  One server clock means one global rollover instant rather than one per
  player: on UTC a daily turns over at noon in New Zealand and mid-afternoon
  the day before on the US west coast; a game whose players live in one place
  sets its zone (`Asia/Shanghai`) so everyone turns over at that midnight.
  That is the default — everyone races the same clock — and why clients
  should show a countdown rather than an hour.

  `config :gamend_core, :quest_clock, :player` reads each player's periods on
  their own clock instead: a daily turns over at their midnight, a weekly at
  their Monday's, from the time zone in their preferences
  (`Gamend.Accounts.TimeZone`; the server's when unknown). The default,
  `:server`, is the server's clock. Only the period moves: windows and every
  timestamp stay UTC. A player whose zone changes mid-day may land on a
  period already played or one not yet started, once.
  """

  import Ecto.Query, warn: false
  use Nebulex.Caching, cache: Gamend.Cache

  require Logger

  alias Gamend.AccountRequired
  alias Gamend.Accounts
  alias Gamend.Accounts.TimeZone
  alias Gamend.AfterCommit
  alias Gamend.Clock
  alias Gamend.Quests.Codes
  alias Gamend.Quests.Quest
  alias Gamend.Quests.QuestCode
  alias Gamend.Quests.QuestProgress
  alias Gamend.Repo

  require Gamend.Quests.PeriodKey, as: PeriodKey
  require Gamend.Quests.QuestCategory, as: QuestCategory
  require Gamend.Quests.QuestCodeStatus, as: QuestCodeStatus
  require Gamend.Quests.QuestFilter, as: QuestFilter
  require Gamend.Quests.QuestReset, as: QuestReset
  require Gamend.Quests.QuestStatus, as: QuestStatus
  require Gamend.Quests.RewardType, as: RewardType
  require Gamend.Notifications.NotificationType, as: NotificationType

  @quests "quests"
  # Every player's completions and claims, for the server's own pages. Its own
  # topic, because a client's `quests` channel is subscribed to `"quests"`: one
  # player's progress is not another's to be sent, nor worth waking every
  # socket for.
  @quest_activity "quests:activity"

  @type user_id :: Ecto.UUID.t()

  # Grace before the recovery sweep retries a claimed-but-ungranted row, so it
  # can't race the post-commit grants of an in-flight claim.
  @reward_retry_grace_s 60

  @statuses_done ~w(completed claimed)

  # Attempts an objective merge gets before it reports contention.
  #
  # Every round of a race has exactly one winner, so a loser only has to
  # outlast the writers ahead of it, and the field shrinks by one each round.
  # What makes a bounded budget work is the jittered pause: without it a burst
  # re-collides in lockstep and the same caller can lose repeatedly. Ten is
  # sized for a client firing events far faster than a player can, not for the
  # normal case, which wins on its first attempt.
  @advance_attempts 10
  @advance_retry_backoff_ms 4

  # Attempts the serialized fallback gets. It only competes with lock-free
  # writers now — every other holder of this lock is queued behind it — and
  # those are bounded by the requests in flight and each leaves once it wins,
  # so this converges rather than needing to outlast an unbounded field.
  @contended_attempts 25

  # ---------------------------------------------------------------------------
  # Cache helpers
  # ---------------------------------------------------------------------------

  defp quests_version do
    Gamend.Cache.get!({:quests, :version}) || 1
  end

  defp invalidate_quests_cache do
    Gamend.Async.run(fn ->
      _ = Gamend.Cache.bump_version({:quests, :version})
      :ok
    end)

    :ok
  end

  # `claimable_count/1` is kept per user (a navbar asks it on every page) and
  # counts the user's `completed` rows, so every write that makes a row
  # completed, takes one out of it or moves what a completed row holds evicts
  # it: an advance or an insert that completes (`claimable_moved/2`), a code
  # redeemed, a claim, a re-arm, an admin's completion or reset, a guest's
  # rows merged. A write that leaves the row `active` or `claimed` on both
  # sides changes nothing the count reads, and `prune_old_periods/0` never
  # deletes a completed row. The definitions' version is in the key: a quest
  # created, changed or deleted asks again.
  defp claimable_key(user_id), do: {:quests, :claimable, quests_version(), user_id}

  defp evict_claimable(user_id) when is_binary(user_id) do
    _ = Gamend.Cache.invalidate(claimable_key(user_id))
    :ok
  end

  # `statuses`: the row's before and after the write.
  defp claimable_moved(user_id, statuses) do
    if QuestStatus.completed() in statuses, do: evict_claimable(user_id), else: :ok
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @pubsub Gamend.PubSub

  @doc "Subscribe to global quest events (definition changes, completions)."
  @spec subscribe_quests() :: :ok | {:error, term()}
  def subscribe_quests do
    with :ok <- Phoenix.PubSub.subscribe(@pubsub, @quests),
         do: Phoenix.PubSub.subscribe(@pubsub, @quest_activity)
  end

  defp broadcast_definition_change do
    invalidate_quests_cache()
    Gamend.Broadcast.publish(@quests, {:quests_changed})
  end

  # Progress ticks go to the user's topic only — a global fan-out of every
  # objective increment would scale with total event volume across all
  # players. Completions/claims are rare enough to broadcast globally.
  defp broadcast_progress(:quest_progress = event, user_id, payload) do
    Gamend.Broadcast.publish("user:#{user_id}", {event, payload})
  end

  defp broadcast_progress(event, user_id, payload) do
    Gamend.Broadcast.publish("user:#{user_id}", {event, payload})
    Gamend.Broadcast.publish(@quest_activity, {event, user_id, payload})
  end

  # ---------------------------------------------------------------------------
  # Definition CRUD (admin)
  # ---------------------------------------------------------------------------

  @doc "Creates a quest definition. Capped by the `max_quests` limit."
  @spec create_quest(map()) :: {:ok, Quest.t()} | {:error, term()}
  def create_quest(attrs) do
    # An uncast embed inserts NULL (not []), so default the lists explicitly on
    # create. Updates must not do this — a missing key there means "keep".
    # `objectives` is required unless the quest is code-only, so [] only ever
    # reaches the table for one of those.
    attrs =
      attrs
      |> normalize_params()
      |> Map.put_new("rewards", [])
      |> Map.put_new("objectives", [])

    max = Gamend.Limits.get(:max_quests)

    result =
      Gamend.Lock.serialize(:quest, "definitions", fn ->
        if Repo.aggregate(Quest, :count) >= max do
          Repo.rollback(:quest_limit_reached)
        else
          case %Quest{} |> Quest.changeset(attrs) |> Repo.insert() do
            {:ok, quest} -> quest
            {:error, changeset} -> Repo.rollback(changeset)
          end
        end
      end)

    case result do
      {:ok, quest} ->
        broadcast_definition_change()
        {:ok, quest}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Updates a quest definition."
  @spec update_quest(Quest.t(), map()) :: {:ok, Quest.t()} | {:error, Ecto.Changeset.t()}
  def update_quest(%Quest{} = quest, attrs) do
    attrs = normalize_params(attrs)

    case quest |> Quest.changeset(attrs) |> Repo.update() do
      {:ok, _} = result ->
        broadcast_definition_change()
        result

      error ->
        error
    end
  end

  @doc "Deletes a quest definition and all related progress."
  @spec delete_quest(Quest.t()) :: {:ok, Quest.t()} | {:error, Ecto.Changeset.t()}
  def delete_quest(%Quest{} = quest) do
    case Repo.delete_giving_way(quest) do
      {:ok, _} = result ->
        broadcast_definition_change()
        result

      error ->
        error
    end
  end

  @doc "Get a quest by ID."
  @spec get_quest(Ecto.UUID.t()) :: Quest.t() | nil
  @decorate cacheable(
              key: {:quests, :get, quests_version(), id},
              match: &(&1 != nil),
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_quest(id), do: Repo.get_uuid(Quest, id)

  @doc "Get a quest by key."
  @spec get_quest_by_key(String.t()) :: Quest.t() | nil
  def get_quest_by_key(key) when is_binary(key) do
    Repo.get_by(Quest, key: key)
  end

  @doc "Returns a changeset for tracking quest changes (used by forms)."
  @spec change_quest(Quest.t(), map()) :: Ecto.Changeset.t()
  def change_quest(%Quest{} = quest, attrs \\ %{}) do
    Quest.changeset(quest, normalize_params(attrs))
  end

  @doc """
  Lists quest definitions (admin view — no per-user state).

  ## Options
  - `:category` — filter by category
  - `:active` — filter by active flag
  - `:search` — substring match on key/title
  - `:page` / `:page_size`
  """
  @spec list_quests(keyword()) :: [Quest.t()]
  def list_quests(opts \\ []) do
    quest_query(opts)
    |> order_by([q], asc: q.sort_order, asc: q.key)
    |> paginate(opts)
    |> Repo.all()
  end

  @doc "Count quest definitions (same filters as `list_quests/1`)."
  @spec count_quests(keyword()) :: non_neg_integer()
  def count_quests(opts \\ []) do
    Repo.aggregate(quest_query(opts), :count, :id)
  end

  @doc """
  Aggregate quest progress counts for the public stats endpoint.

  Grouped by status in one query — `quest_progress` carries a partial index on
  completed rows, and the group-by reads the same rows the listing already does.
  """
  @spec stats() :: %{
          quests_total: non_neg_integer(),
          completed: non_neg_integer(),
          claimed: non_neg_integer()
        }
  def stats do
    Gamend.Cache.cached({:quests, :stats}, [ttl: Gamend.Cache.ttl()], fn ->
      by_status =
        from(p in QuestProgress, group_by: p.status, select: {p.status, count(p.id)})
        |> Repo.all()
        |> Map.new()

      %{
        quests_total: Repo.aggregate(Quest, :count, :id),
        completed: Map.get(by_status, "completed", 0),
        claimed: Map.get(by_status, "claimed", 0)
      }
    end)
  end

  defp quest_query(opts) do
    Quest
    |> maybe_filter_category(Keyword.get(opts, :category))
    |> maybe_filter_active(Keyword.get(opts, :active))
    |> maybe_search(Keyword.get(opts, :search))
  end

  defp maybe_filter_category(query, nil), do: query
  defp maybe_filter_category(query, category), do: where(query, [q], q.category == ^category)

  defp maybe_filter_active(query, nil), do: query
  defp maybe_filter_active(query, active), do: where(query, [q], q.active == ^active)

  defp maybe_search(query, nil), do: query
  defp maybe_search(query, ""), do: query

  defp maybe_search(query, term) do
    pattern = "%" <> Repo.escape_like(String.downcase(term)) <> "%"

    where(
      query,
      [q],
      fragment("lower(?) LIKE ? ESCAPE '\\'", q.key, ^pattern) or
        fragment("lower(?) LIKE ? ESCAPE '\\'", q.title, ^pattern)
    )
  end

  @doc "All active quest definitions (cached — this backs event dispatch)."
  @spec active_quests() :: [Quest.t()]
  @decorate cacheable(
              key: {:quests, :active_all, quests_version()},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def active_quests do
    from(q in Quest, where: q.active == true, order_by: [asc: q.sort_order, asc: q.key])
    |> Repo.all()
  end

  @doc """
  The active quests a reader who is not signed in may see: every one but those
  only a code finishes, which list for a player once they redeem them.
  """
  @spec catalog() :: [Quest.t()]
  def catalog, do: Enum.reject(active_quests(), & &1.code_only)

  @doc """
  The active quests with an objective listening to `event`.

  `report_event/4` is the hottest write a player makes, and scanning every
  active quest to find the handful that care would be linear in the size
  of the whole catalogue, so a host that adds a large family of quests — one
  per language, say — would pay for all of them on every unrelated event.

  Cached **per event**, not as one grouped map. Nebulex copies a value out on
  read, so a single map of every event's quests would copy the entire
  catalogue on every lookup, which is the cost this exists to remove. One key
  per event copies only the quests that event can advance.

  Both keys carry `quests_version/0`, so creating, updating or deleting a
  definition drops these along with `active_quests/0`.
  """
  @spec active_quests_for_event(String.t()) :: [Quest.t()]
  def active_quests_for_event(event) when is_binary(event) do
    Gamend.Cache.cached(
      {:quests, :for_event, event, quests_version()},
      [ttl: Gamend.Cache.ttl()],
      fn ->
        Enum.filter(active_quests(), fn quest ->
          Enum.any?(quest.objectives, &(&1.event == event))
        end)
      end
    )
  end

  # ---------------------------------------------------------------------------
  # Event dispatch (the engine)
  # ---------------------------------------------------------------------------

  @doc """
  Report a gameplay event for a user, advancing every matching active quest.

  `meta` narrows objective matching: an objective with `params` only advances
  when every param key/value is present in `meta`.

  Returns `{:ok, progress_rows}` for the quests that advanced.
  """
  @spec report_event(user_id(), String.t(), pos_integer(), map()) ::
          {:ok, [QuestProgress.t()]}
  def report_event(user_id, event, amount \\ 1, meta \\ %{})
      when is_binary(user_id) and is_binary(event) and is_integer(amount) and amount > 0 and
             is_map(meta) do
    now = DateTime.utc_now(:second)
    meta = Gamend.Parse.string_keys(meta)

    advanced =
      event
      |> active_quests_for_event()
      |> Enum.filter(fn quest ->
        within_window?(quest, now) and quest_listens_to?(quest, event, meta) and
          not done_cached?(user_id, quest, now)
      end)
      |> filter_prerequisites_met(user_id)
      |> Enum.flat_map(fn quest ->
        case advance_quest(user_id, quest, event, amount, meta, now) do
          {:ok, %QuestProgress{} = progress} -> [progress]
          _ -> []
        end
      end)

    {:ok, advanced}
  end

  # One query for every prerequisite instead of one per quest. Snapshotted
  # before anything advances, so one event can't both complete a prerequisite
  # and advance its dependent chain.
  defp filter_prerequisites_met(quests, user_id) do
    done = done_prerequisites(user_id, Enum.map(quests, & &1.prerequisite_quest_key))

    Enum.filter(quests, fn quest ->
      is_nil(quest.prerequisite_quest_key) or quest.prerequisite_quest_key in done
    end)
  end

  defp done_prerequisites(nil, _keys), do: MapSet.new()

  defp done_prerequisites(user_id, keys) do
    keys = keys |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if keys == [] do
      MapSet.new()
    else
      from(p in QuestProgress,
        where: p.user_id == ^user_id and p.quest_key in ^keys and p.status in ^@statuses_done,
        select: p.quest_key
      )
      |> Repo.all()
      |> MapSet.new()
    end
  end

  @doc """
  Moves `from_user_id`'s quest progress onto `to_user_id` for every quest
  period the account has no row for, the way a guest's play joins the
  account they log in to (`Gamend.Accounts.GuestMerge`). The account's own
  rows are never touched: a period both played stays the account's, and
  what was claimed stays claimed. Answers how many rows moved.
  """
  @spec merge_user_progress(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def merge_user_progress(from_user_id, to_user_id)
      when is_binary(from_user_id) and is_binary(to_user_id) and from_user_id != to_user_id do
    taken =
      from(p in QuestProgress,
        where: p.user_id == ^to_user_id,
        select: {p.quest_key, p.period_key}
      )
      |> Repo.all()
      |> MapSet.new()

    now = DateTime.utc_now(:second)

    # One row at a time, each its own write, and the unique index decides.
    # `taken` was read before the moves, so the account can play one of these
    # periods in between: one `update_all` over every row then failed on that
    # row's unique index, raised, and moved none of them. Now that row stays
    # the guest's (the account's own play wins) and the others still move.
    from(p in QuestProgress, where: p.user_id == ^from_user_id)
    |> Repo.all()
    |> Enum.reject(&MapSet.member?(taken, {&1.quest_key, &1.period_key}))
    |> Enum.count(fn progress ->
      moved =
        progress
        |> Ecto.Changeset.change(user_id: to_user_id, updated_at: now)
        |> Ecto.Changeset.unique_constraint([:user_id, :quest_key, :period_key])
        |> Repo.update()

      match?({:ok, _}, moved)
    end)
    |> tap(fn _moved ->
      evict_claimable(from_user_id)
      evict_claimable(to_user_id)
    end)
  end

  # Once a period's row is completed/claimed it can never advance again, so
  # later events skip the advisory lock entirely via a cached marker. For
  # never-resetting quests (achievements) this makes the steady state free:
  # after the first post-completion no-op, events cost one L1 cache read.
  # Keyed by quests_version so definition changes drop all markers; admin
  # resets invalidate the specific key across nodes.
  @done_marker_ttl_ms :timer.hours(1)

  defp done_marker_key(user_id, quest, now) do
    {:quests, :done, quests_version(), user_id, quest.key, period_key(quest, clock(user_id, now))}
  end

  defp done_cached?(user_id, quest, now) do
    Gamend.Cache.get!(done_marker_key(user_id, quest, now)) == true
  end

  # A `repeat` quest breaks the premise: it re-arms the instant its reward is
  # paid, and `period_key/2` is the constant "static" for it, so a marker would
  # never roll over and would suppress every later event for the whole TTL —
  # one completion per hour instead of an endless quest. And it banks while it
  # waits for its claim, so every event has to reach the row.
  defp mark_done(_user_id, %Quest{reset: QuestReset.repeat()}, _now), do: :ok

  defp mark_done(user_id, quest, now) do
    _ = Gamend.Cache.put(done_marker_key(user_id, quest, now), true, ttl: @done_marker_ttl_ms)
    :ok
  end

  defp quest_listens_to?(%Quest{objectives: objectives}, event, meta) do
    Enum.any?(objectives, &objective_matches?(&1, event, meta))
  end

  defp objective_matches?(objective, event, meta) do
    objective.event == event and params_match?(objective.params, meta)
  end

  defp params_match?(params, _meta) when params == %{} or is_nil(params), do: true

  defp params_match?(params, meta) do
    Enum.all?(params, fn {k, v} -> Map.get(meta, k) == v end)
  end

  defp within_window?(%Quest{starts_at: starts_at, ends_at: ends_at}, now) do
    (is_nil(starts_at) or DateTime.compare(starts_at, now) != :gt) and
      (is_nil(ends_at) or DateTime.compare(ends_at, now) == :gt)
  end

  # Advance one quest for one user. Side effects run after the write lands.
  #
  # No advisory lock: a per-(user, quest) lock over the whole
  # read-modify-write costs a transaction and a lock round trip on the hottest
  # write a player makes (the load test puts a locked write at 966/s against
  # 4,266/s unlocked). What needs protecting is the objective merge: read the
  # JSON map, add `amount` to the objectives this event matches, write it back.
  # Two events arriving together both read the same map, and the second write
  # would drop the first's increment without a trace.
  #
  # `lock_version` closes that without a lock and without adapter-specific
  # JSON SQL. The UPDATE carries the version it read, so the loser of a race
  # matches no row and `do_advance/7` re-reads and merges again against what
  # actually landed. Claiming, re-arming and reward grants bump the same
  # counter, so a claim landing mid-merge is caught too.
  defp advance_quest(user_id, quest, event, amount, meta, now) do
    outcome =
      case do_advance(user_id, quest, event, amount, meta, now, @advance_attempts) do
        :contended -> advance_serialized(user_id, quest, event, amount, meta, now)
        other -> other
      end

    case outcome do
      {:advanced, progress} ->
        broadcast_progress(:quest_progress, user_id, progress)
        {:ok, progress}

      {:completed, progress} ->
        mark_done(user_id, quest, now)
        on_completed(user_id, quest, progress)
        {:ok, progress}

      :done ->
        mark_done(user_id, quest, now)
        :noop

      :noop ->
        :noop

      {:error, reason} ->
        Logger.warning("quest advance failed for #{quest.key}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp do_advance(user_id, quest, event, amount, meta, now, attempts_left) do
    period_key = period_key(quest, clock(user_id, now))

    progress =
      Repo.get_by(QuestProgress,
        user_id: user_id,
        quest_key: quest.key,
        period_key: period_key
      )

    outcome =
      case progress do
        nil ->
          insert_under_cap(user_id, quest, event, amount, meta, now, period_key)

        %QuestProgress{status: QuestStatus.active()} = progress ->
          update_progress(progress, quest, event, amount, meta, now)

        # A repeat run waiting for its claim, or mid-claim, keeps counting:
        # what passes the target is the next run (see "Resets").
        %QuestProgress{} = progress when quest.reset == QuestReset.repeat() ->
          update_progress(progress, quest, event, amount, meta, now)

        %QuestProgress{} ->
          :done
      end

    case outcome do
      :stale when attempts_left > 1 ->
        Process.sleep(:rand.uniform(@advance_retry_backoff_ms))
        do_advance(user_id, quest, event, amount, meta, now, attempts_left - 1)

      # Out of attempts. The caller decides what to do about it — this
      # function has no business dropping the increment on the floor.
      :stale ->
        :contended

      other ->
        other
    end
  end

  # The floor under the optimistic path.
  #
  # Every round of a version race has exactly one winner, so with enough
  # writers on one row a given caller can lose its whole budget — 25 events
  # arriving together for one player's quest does it, and the load test proved
  # it does rather than leaving it as a worry. Returning an error there would
  # drop a player's progress, which is the failure this path exists to prevent,
  # so contention falls back to the advisory lock the optimistic write
  # replaced: slower, but it queues instead of racing, so the increment lands.
  #
  # The optimistic guard stays on inside the lock. The lock excludes other
  # *lock holders*, not the lock-free writers, so the version check is still
  # what makes the merge safe — the lock only guarantees this caller stops
  # competing with an unbounded field and eventually wins.
  # The retry loop is *around* the lock, not inside it.
  #
  # `Lock.serialize/3` opens a transaction, which on SQLite means holding the
  # single pooled write connection. Running the 25-attempt loop inside it parked
  # that connection through every `Process.sleep/1` — tens of milliseconds of
  # pure sleeping plus fifty round trips — while every other write in the
  # application queued behind it. One attempt per lock acquisition means the
  # writer is released between tries, and a contended caller waits its turn
  # rather than blocking the node.
  defp advance_serialized(user_id, quest, event, amount, meta, now, attempts_left \\ nil) do
    attempts_left = attempts_left || @contended_attempts

    result =
      Gamend.Lock.serialize(:quest, "#{user_id}:#{quest.key}", fn ->
        do_advance(user_id, quest, event, amount, meta, now, 1)
      end)

    case result do
      {:ok, :contended} when attempts_left > 1 ->
        Process.sleep(:rand.uniform(@advance_retry_backoff_ms))
        advance_serialized(user_id, quest, event, amount, meta, now, attempts_left - 1)

      {:ok, :contended} ->
        {:error, :contended}

      {:ok, outcome} ->
        outcome

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A new row is the one write that adds to `max_active_quests_per_user`'s
  # count, so the count and the insert run under the user's lock. Counted
  # with no lock, events for several quests arriving together (a match's end
  # reporting each objective) all counted one under the cap and all inserted,
  # past it, and nothing said so. Only a player's first event of a quest in a
  # period takes the lock; every later one updates its row lock-free.
  defp insert_under_cap(user_id, quest, event, amount, meta, now, period_key) do
    Gamend.Lock.serialize("quest_rows", user_id, fn ->
      cond do
        # Inserted since our read, by an event that held the lock first:
        # re-read and merge into it.
        Repo.exists?(
          from p in QuestProgress,
            where:
              p.user_id == ^user_id and p.quest_key == ^quest.key and
                  p.period_key == ^period_key
        ) ->
          :stale

        under_user_cap?(user_id, now) ->
          insert_progress(user_id, quest, event, amount, meta, now, period_key)

        true ->
          :noop
      end
    end)
    |> case do
      {:ok, outcome} -> outcome
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert_progress(user_id, quest, event, amount, meta, now, period_key) do
    objective_progress = merge_objectives(%{}, quest, event, amount, meta)
    completed? = all_objectives_met?(objective_progress, quest)

    # The quest was read before this; deleted since, its progress has nothing
    # to belong to, and the event simply advances nothing.
    Repo.rescue_foreign_key(:quest_gone, fn ->
      %QuestProgress{}
      |> QuestProgress.changeset(%{
        user_id: user_id,
        quest_key: quest.key,
        period_key: period_key,
        objective_progress: objective_progress,
        status: if(completed?, do: QuestStatus.completed(), else: QuestStatus.active()),
        completed_at: if(completed?, do: now)
      })
      # Under the lock's transaction, a constraint the insert hits (a row an
      # admin completion or a guest merge wrote meanwhile, the quest deleted)
      # must not abort it on Postgres: a savepoint answers it as a changeset
      # and the transaction goes on.
      |> Repo.insert(mode: :savepoint)
    end)
    |> case do
      {:ok, progress} ->
        claimable_moved(user_id, [progress.status])
        {if(completed?, do: :completed, else: :advanced), progress}

      {:error, :quest_gone} ->
        :done

      {:error, changeset} ->
        # Someone else created this user's row for this period first. Their
        # merge is the row's state now, so re-read and add this event to it
        # rather than reporting a conflict the caller cannot act on.
        if unique_violation?(changeset), do: :stale, else: {:error, changeset}
    end
  end

  defp unique_violation?(%Ecto.Changeset{errors: errors}) do
    Enum.any?(errors, fn {_field, {_message, opts}} ->
      Keyword.get(opts, :constraint) == :unique
    end)
  end

  defp update_progress(progress, quest, event, amount, meta, now) do
    objective_progress = merge_objectives(progress.objective_progress, quest, event, amount, meta)

    if objective_progress == progress.objective_progress do
      :noop
    else
      # A claimed row is a repeat run mid-claim: its re-arm decides what it
      # becomes, from the counts this write leaves.
      status =
        cond do
          progress.status == QuestStatus.claimed() -> QuestStatus.claimed()
          all_objectives_met?(objective_progress, quest) -> QuestStatus.completed()
          true -> QuestStatus.active()
        end

      completed_at =
        case {progress.status, status} do
          {QuestStatus.active(), QuestStatus.completed()} -> now
          {QuestStatus.active(), _} -> nil
          _ -> progress.completed_at
        end

      # A banked repeat run is a completion too, but only once per target's
      # worth: every win counting toward the next run is not one.
      new_run? =
        runs_finished(objective_progress, quest) >
          runs_finished(progress.objective_progress, quest)

      changeset =
        progress
        |> QuestProgress.changeset(%{
          objective_progress: objective_progress,
          status: status,
          completed_at: completed_at
        })
        |> Ecto.Changeset.optimistic_lock(:lock_version)

      try do
        case Repo.update(changeset) do
          {:ok, updated} ->
            claimable_moved(updated.user_id, [progress.status, updated.status])
            {if(new_run?, do: :completed, else: :advanced), updated}

          {:error, changeset} ->
            {:error, changeset}
        end
      rescue
        # The version moved between the read and the write: this merge was
        # computed against a row that no longer exists in that shape.
        Ecto.StaleEntryError -> :stale
      end
    end
  end

  defp merge_objectives(current, quest, event, amount, meta) do
    quest.objectives
    |> Enum.with_index()
    |> Enum.reduce(current, fn {objective, index}, acc ->
      if objective_matches?(objective, event, meta) do
        key = Integer.to_string(index)
        count = Map.get(acc, key, 0) + amount
        # Uncapped for a repeat quest: past the target is the next run, banked.
        Map.put(
          acc,
          key,
          if(quest.reset == QuestReset.repeat(), do: count, else: min(objective.target, count))
        )
      else
        acc
      end
    end)
  end

  defp all_objectives_met?(objective_progress, quest) do
    quest.objectives
    |> Enum.with_index()
    |> Enum.all?(fn {objective, index} ->
      Map.get(objective_progress, Integer.to_string(index), 0) >= objective.target
    end)
  end

  # Whole runs the counts hold: one for a finished run, more for a repeat row
  # that banked. The slowest objective decides.
  defp runs_finished(objective_progress, quest) do
    quest.objectives
    |> Enum.with_index()
    |> Enum.map(fn {objective, index} ->
      div(
        Map.get(objective_progress || %{}, Integer.to_string(index), 0),
        max(objective.target, 1)
      )
    end)
    |> Enum.min(fn -> 0 end)
  end

  # What a claim leaves a repeat row: one run's worth off every objective.
  defp spend_run(objective_progress, quest) do
    quest.objectives
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {objective, index}, acc ->
      key = Integer.to_string(index)
      left = Map.get(objective_progress || %{}, key, 0) - objective.target
      if left > 0, do: Map.put(acc, key, left), else: acc
    end)
  end

  @doc "True when the quest's prerequisite (if any) is completed by the user."
  @spec prerequisite_met?(user_id(), Quest.t()) :: boolean()
  def prerequisite_met?(_user_id, %Quest{prerequisite_quest_key: nil}), do: true

  def prerequisite_met?(user_id, %Quest{prerequisite_quest_key: prereq}) do
    Repo.exists?(
      from p in QuestProgress,
        where: p.user_id == ^user_id and p.quest_key == ^prereq and p.status in ^@statuses_done
    )
  end

  # Caps how many in-flight progress rows a user can hold in the *current*
  # periods; excess events are ignored rather than erroring. Only meaningful
  # under `insert_under_cap/7`'s lock.
  defp under_user_cap?(user_id, now) do
    max = Gamend.Limits.get(:max_active_quests_per_user)

    periods = current_period_keys(clock(user_id, now))

    count =
      from(p in QuestProgress,
        where:
          p.user_id == ^user_id and p.status == ^QuestStatus.active() and p.period_key in ^periods
      )
      |> Repo.aggregate(:count)

    count < max
  end

  # ---------------------------------------------------------------------------
  # Completion side effects
  # ---------------------------------------------------------------------------

  defp announce_completed(user_id, quest, progress) do
    broadcast_progress(:quest_completed, user_id, progress)
    send_completion_notification(user_id, quest, progress)

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_quest_completed, [progress])
    end)

    :ok
  end

  defp on_completed(user_id, quest, progress) do
    announce_completed(user_id, quest, progress)

    # A run banked while the row is mid-claim is claimed by that claim's
    # re-arm (`do_claim/3`), not here. A guest's waits for registration when
    # claiming needs an account (`Gamend.AccountRequired`).
    if quest.auto_claim and progress.status == QuestStatus.completed() and
         AccountRequired.allowed?(user_id, :quest_claims) do
      case do_claim(user_id, quest, skip_hooks: true) do
        {:ok, _} ->
          :ok

        {:error, reason} ->
          Logger.warning("auto-claim failed for #{quest.key}: #{inspect(reason)}")
      end
    end

    :ok
  end

  defp send_completion_notification(user_id, quest, progress) do
    # A notification is a stored string, not a rendered one, so the `%{n}` of a
    # repeat quest has to be collapsed here — nothing downstream knows which
    # run this was by the time it is read.
    quest = quest |> resolve_counter(progress) |> render_counter()

    # The stored title is the fallback; the notifications UI re-titles by
    # type + metadata (quests categorised "achievement" keep that flavor).
    title =
      if quest.category == QuestCategory.achievement(),
        do: "Achievement unlocked: #{quest.title}",
        else: "Quest completed: #{quest.title}"

    Gamend.Async.run(fn ->
      Gamend.Notifications.admin_create_notification(user_id, user_id, %{
        "title" => title,
        "content" => "",
        "metadata" => %{
          "type" => NotificationType.quest_completed(),
          "quest_key" => quest.key,
          "category" => quest.category,
          "quest_title" => quest.title
        }
      })
    end)
  end

  # ---------------------------------------------------------------------------
  # Claiming & rewards
  # ---------------------------------------------------------------------------

  @doc """
  Claim a completed quest's rewards: its oldest finished run still waiting,
  whatever period it finished in, so claiming again pays the next one.

  Runs the `before_quest_claim` pipeline hook (veto), then transitions
  `completed → claimed` atomically — only the winner grants rewards.

  A guest is refused with `:account_required` when the host requires an
  account to claim (`Gamend.AccountRequired`, `:quest_claims`); the quest
  stays completed and pays once they register.

  Returns `{:ok, %{progress: progress, rewards: rewards}}` or
  `{:error, :quest_not_found | :account_required | :not_completed |
  :already_claimed | term()}`.
  """
  @spec claim(user_id(), String.t(), keyword()) ::
          {:ok, %{progress: QuestProgress.t(), rewards: [map()]}} | {:error, term()}
  def claim(user_id, quest_key, opts \\ [])
      when is_binary(user_id) and is_binary(quest_key) do
    case get_quest_by_key(quest_key) do
      nil ->
        {:error, :quest_not_found}

      quest ->
        if AccountRequired.allowed?(user_id, :quest_claims),
          do: do_claim(user_id, quest, opts),
          else: {:error, :account_required}
    end
  end

  # ---------------------------------------------------------------------------
  # Redemption codes
  # ---------------------------------------------------------------------------

  @doc """
  Redeems a code for a player: finishes its `code_only` quest and pays it at
  once, whatever the quest's `auto_claim` says. Spaces, dashes, letter case and
  full-width characters in `token` do not matter.

  `before_quest_claim` runs first, given a `%QuestProgress{}` not yet written
  (no `id`, `code_id` set, the code's metadata on it), so a veto spends nothing.
  It is where a game refuses what the code alone does not: a guest on a shared
  code, a player below some level.

  A guest may redeem any code unless the host requires an account to claim
  (`Gamend.AccountRequired`, `:quest_claims`). Guests are not stopped from
  redeeming a shared code on several devices and signing each in to one
  account, since the wallet moves with a guest; veto it in the hook if a game's
  currency needs that.

  Answers what `claim/3` answers, or `{:error, reason}`: `:code_not_found`
  (unknown, revoked, used up, disabled, out of its window: one answer for every
  miss), `:already_redeemed` (this player has this quest, by any code),
  `:account_required`, `{:hook_rejected, reason}`.
  """
  @spec redeem_code(user_id(), String.t()) ::
          {:ok, %{progress: QuestProgress.t(), rewards: [map()]}}
          | {:error,
             :code_not_found | :already_redeemed | :account_required | {:hook_rejected, term()}}
  def redeem_code(user_id, token) when is_binary(user_id) and is_binary(token) do
    # race-safe: everything before the write only refuses early. One per player
    # is the unique index on `quest_progress`, capacity the conditional update
    # in `take_code_use/2`, both in `write_redemption/4`.
    now = DateTime.utc_now(:second)

    with {:ok, code, quest} <- open_code(token, now),
         :ok <- not_redeemed(user_id, quest),
         :ok <- has_uses_left(code),
         :ok <- account_allows_redeem(user_id),
         :ok <- run_before_redeem(user_id, quest, code),
         {:ok, progress} <- write_redemption(user_id, quest, code, now) do
      announce_completed(user_id, quest, progress)
      pay_redemption(user_id, quest)
    end
  end

  @doc """
  Whether a code would be accepted from someone who has no quests yet: it
  exists, is not revoked or used up, and its quest is open. What a page checks
  before it makes a guest account for a visitor, so a typo makes no account.
  """
  @spec code_open?(String.t()) :: boolean()
  def code_open?(token) when is_binary(token) do
    case open_code(token, DateTime.utc_now(:second)) do
      {:ok, code, _quest} -> has_uses_left(code) == :ok
      {:error, :code_not_found} -> false
    end
  end

  @doc """
  What a redeem page lists: the quests codes can finish now, each with this
  viewer's row if they have redeemed it. `user_id` may be nil. A `hidden` quest
  stays off the list until redeemed, while its codes work as usual: a key the
  admin does not want advertised.

  ## Options
  - `:quest` — just this quest key, what a link to one uses
  - `:page` / `:page_size`
  """
  @spec redeemable(user_id() | nil, keyword()) :: %{
          entries: [%{quest: Quest.t(), progress: QuestProgress.t() | nil, claimable: boolean()}],
          total: non_neg_integer()
        }
  def redeemable(user_id, opts \\ []) do
    now = DateTime.utc_now(:second)
    only = Keyword.get(opts, :quest)

    quests =
      active_quests()
      |> Enum.filter(&(&1.code_only and within_window?(&1, now) and only in [nil, &1.key]))
      |> host_visible(user_id)

    rows = redeemed_rows(user_id, quests)

    entries =
      quests
      |> Enum.reject(&(&1.hidden and not Map.has_key?(rows, &1.key)))
      |> Enum.map(fn quest ->
        progress = Map.get(rows, quest.key)

        %{
          quest: quest,
          progress: progress,
          claimable: progress != nil and progress.status == QuestStatus.completed()
        }
      end)

    %{entries: page_slice(entries, opts), total: length(entries)}
  end

  @doc "Whether a redeem page has anything to offer: a listed code-only quest is open."
  @spec any_redeemable?() :: boolean()
  def any_redeemable? do
    now = DateTime.utc_now(:second)
    Enum.any?(active_quests(), &(&1.code_only and not &1.hidden and within_window?(&1, now)))
  end

  defp redeemed_rows(nil, _quests), do: %{}

  defp redeemed_rows(user_id, quests) do
    keys = Enum.map(quests, & &1.key)

    from(p in QuestProgress, where: p.user_id == ^user_id and p.quest_key in ^keys)
    |> Repo.all()
    |> Map.new(&{&1.quest_key, &1})
  end

  defp open_code(token, now) do
    with %QuestCode{status: QuestCodeStatus.active(), quest: %Quest{} = quest} = code <-
           Codes.find(token),
         true <- quest.code_only and quest.active and within_window?(quest, now) do
      {:ok, code, quest}
    else
      _ -> {:error, :code_not_found}
    end
  end

  defp not_redeemed(user_id, quest) do
    redeemed? =
      Repo.exists?(
        from p in QuestProgress, where: p.user_id == ^user_id and p.quest_key == ^quest.key
      )

    if redeemed?, do: {:error, :already_redeemed}, else: :ok
  end

  defp has_uses_left(%QuestCode{max_uses: max, uses: uses}) when is_integer(max) and uses >= max,
    do: {:error, :code_not_found}

  defp has_uses_left(%QuestCode{}), do: :ok

  defp account_allows_redeem(user_id) do
    if AccountRequired.allowed?(user_id, :quest_claims),
      do: :ok,
      else: {:error, :account_required}
  end

  defp run_before_redeem(user_id, quest, code) do
    pending = %QuestProgress{
      user_id: user_id,
      quest_key: quest.key,
      period_key: PeriodKey.static(),
      status: QuestStatus.completed(),
      code_id: code.id,
      metadata: code.metadata
    }

    case Gamend.Hooks.internal_call(:before_quest_claim, [user_id, quest, pending]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  # Each rule is held by a write. The conditional update goes last, so a
  # popular code's row is locked only across the commit. The foreign key's
  # `FOR KEY SHARE` from the insert does not conflict with that update's
  # `FOR NO KEY UPDATE`.
  defp write_redemption(user_id, quest, code, now) do
    # The quest deleted since the read. SQLite names no constraint, so the
    # changeset's `foreign_key_constraint` cannot answer it there.
    Repo.rescue_foreign_key(:code_not_found, fn ->
      AfterCommit.transaction(fn ->
        progress = insert_redeemed(user_id, quest, code, now)
        take_code_use(code, now)
        progress
      end)
    end)
  end

  defp insert_redeemed(user_id, quest, code, now) do
    %QuestProgress{code_id: code.id}
    |> QuestProgress.changeset(%{
      user_id: user_id,
      quest_key: quest.key,
      period_key: PeriodKey.static(),
      status: QuestStatus.completed(),
      completed_at: now,
      metadata: code.metadata
    })
    |> Repo.insert()
    |> case do
      {:ok, progress} ->
        evict_claimable(user_id)
        progress

      # A foreign key: the quest or the code went away since the read.
      {:error, changeset} ->
        Repo.rollback(
          if unique_violation?(changeset), do: :already_redeemed, else: :code_not_found
        )
    end
  end

  # A capped code counts its uses on its row, and the cap holds in that
  # conditional update. An uncapped one has no count to keep: the update made
  # every redeem of a public code wait on that one row, one after another.
  # Its row is read `FOR SHARE` instead (`max_uses` is fixed at creation),
  # which redeems hold side by side and a revoke's update waits for, so a
  # code revoked is revoked for every redeem that commits after it.
  defp take_code_use(%QuestCode{max_uses: nil} = code, _now) do
    active? =
      from(c in QuestCode, where: c.id == ^code.id and c.status == ^QuestCodeStatus.active())
      |> Repo.lock_rows(:share)
      |> Repo.exists?()

    if active?, do: :ok, else: Repo.rollback(:code_not_found)
  end

  defp take_code_use(code, now) do
    from(c in QuestCode,
      where:
        c.id == ^code.id and c.status == ^QuestCodeStatus.active() and
          not is_nil(c.max_uses) and c.uses < c.max_uses
    )
    |> Repo.compare_and_set(set: [updated_at: now], inc: [uses: 1])
    |> case do
      {:ok, _code} -> :ok
      {:error, :precondition_failed} -> Repo.rollback(:code_not_found)
    end
  end

  # Paying is the quest claim, unchanged: `completed → claimed` is conditional,
  # grants carry idempotency keys, and a crash here leaves a completed row that
  # lists as claimable, so nothing is lost. The player pressing Claim on that
  # row in the same instant is the one way to lose this flip.
  defp pay_redemption(user_id, quest) do
    case do_claim(user_id, quest, skip_hooks: true) do
      {:error, :already_claimed} -> {:error, :already_redeemed}
      result -> result
    end
  end

  @doc "A redemption code by id, or nil."
  @spec get_code(Ecto.UUID.t()) :: QuestCode.t() | nil
  defdelegate get_code(id), to: Codes, as: :get

  @doc "Makes one redemption code with a chosen token (see `Gamend.Quests.Codes.create/2`)."
  @spec create_code(Quest.t(), map()) ::
          {:ok, QuestCode.t()} | {:error, :not_code_only | Ecto.Changeset.t()}
  defdelegate create_code(quest, attrs), to: Codes, as: :create

  @doc "Makes `count` random redemption codes (see `Gamend.Quests.Codes.generate/3`)."
  @spec generate_codes(Quest.t(), integer(), keyword()) ::
          {:ok, non_neg_integer()}
          | {:error, :not_code_only | :invalid_count | :too_many_codes | Ecto.Changeset.t()}
  defdelegate generate_codes(quest, count, opts \\ []), to: Codes, as: :generate

  @doc "One quest's redemption codes, newest first (see `Gamend.Quests.Codes.list/2`)."
  @spec list_codes(String.t(), keyword()) :: [QuestCode.t()]
  defdelegate list_codes(quest_key, opts \\ []), to: Codes, as: :list

  @doc "How many redemption codes match (same filters as `list_codes/2`)."
  @spec count_codes(String.t(), keyword()) :: non_neg_integer()
  defdelegate count_codes(quest_key, opts \\ []), to: Codes, as: :count

  @doc "Revokes a redemption code (status `revoked`) or restores it (`active`)."
  @spec set_code_status(Ecto.UUID.t(), String.t()) ::
          {:ok, QuestCode.t()} | {:error, :code_not_found | :invalid_state}
  defdelegate set_code_status(code_id, status), to: Codes, as: :set_status

  defp do_claim(user_id, quest, opts) do
    now = DateTime.utc_now(:second)
    progress = claim_target(user_id, quest, now)

    with {:ok, progress} <- claimable(progress),
         :ok <- run_before_claim(user_id, quest, progress, opts),
         {:ok, progress} <- transition_to_claimed(progress, now) do
      rewards = grant_rewards(user_id, quest, progress)
      # Re-arm AFTER granting, never before: the claimed row is what makes the
      # payout exactly-once, and re-arming first would reopen the quest with
      # its reward still unpaid. A crash in between leaves the row claimed with
      # rewards_granted_at set, which `rearm_repeat_quests/1` heals on the next
      # read rather than stranding the player on a quest that never comes back.
      rearmed = maybe_rearm(quest, progress, now)
      progress = Repo.get_uuid(QuestProgress, progress.id)

      broadcast_progress(:quest_claimed, user_id, progress)

      Gamend.Async.run(fn ->
        Gamend.Hooks.internal_call(:after_quest_claimed, [progress])
      end)

      # An auto-claim quest never leaves a run waiting, banked ones included.
      if quest.auto_claim and rearmed == {:rearmed, :banked} do
        _ = do_claim(user_id, quest, skip_hooks: true)
      end

      {:ok, %{progress: progress, rewards: rewards}}
    end
  end

  # The row a claim pays: the oldest completed one, any period, else the
  # current period's (which says why there is nothing to claim).
  defp claim_target(user_id, quest, now) do
    from(p in QuestProgress,
      where:
        p.user_id == ^user_id and p.quest_key == ^quest.key and
          p.status == ^QuestStatus.completed(),
      order_by: [asc: p.completed_at, asc: p.period_key],
      limit: 1
    )
    |> Repo.one()
    |> case do
      nil ->
        Repo.get_by(QuestProgress,
          user_id: user_id,
          quest_key: quest.key,
          period_key: period_key(quest, clock(user_id, now))
        )

      progress ->
        progress
    end
  end

  # A `repeat` quest is available again the instant its reward is paid. The row
  # is reused rather than replaced so nothing else has to learn a new period
  # scheme — `claim_count` is what keeps the next payout's idempotency key
  # distinct from this one's. One run's worth comes off the counts
  # (`spend_run/2`); a row that banked more stays completed for the next claim.
  defp maybe_rearm(%Quest{reset: QuestReset.repeat()} = quest, %QuestProgress{id: id}, now),
    do: rearm(quest, id, now, @advance_attempts)

  defp maybe_rearm(_quest, _progress, _now), do: :noop

  # Read, spend, write against the version read: an advance banking a run
  # between the two moves `lock_version`, and the retry spends from its counts.
  defp rearm(quest, id, now, attempts_left) do
    case Repo.get_uuid(QuestProgress, id) do
      %QuestProgress{status: QuestStatus.claimed(), rewards_granted_at: %DateTime{}} = row ->
        left = spend_run(row.objective_progress, quest)
        banked? = all_objectives_met?(left, quest)

        {count, _} =
          from(p in QuestProgress,
            where:
              p.id == ^id and p.status == ^QuestStatus.claimed() and
                p.lock_version == ^row.lock_version
          )
          |> Repo.update_all(
            set: [
              status: if(banked?, do: QuestStatus.completed(), else: QuestStatus.active()),
              objective_progress: left,
              completed_at: if(banked?, do: now),
              claimed_at: nil,
              rewards_granted_at: nil,
              updated_at: now
            ],
            inc: [claim_count: 1, lock_version: 1]
          )

        cond do
          count == 1 ->
            evict_claimable(row.user_id)
            {:rearmed, if(banked?, do: :banked, else: :open)}

          attempts_left > 1 ->
            Process.sleep(:rand.uniform(@advance_retry_backoff_ms))
            rearm(quest, id, now, attempts_left - 1)

          true ->
            # Left claimed and paid: `rearm_repeat_quests/1` heals it on the
            # player's next read.
            Logger.warning("quest re-arm contended for #{quest.key} (progress #{id})")
            {:error, :contended}
        end

      _ ->
        # Re-armed already, or its grant has not finished.
        :noop
    end
  end

  @counter_placeholder "%{n}"

  @doc """
  Works out which run of a `repeat` quest a player is on, into `:counter`.

  A repeat quest is one definition and one row that re-arms forever, so it has
  no natural way to say *which* run the player is on — the card reads the same
  the tenth time as the first. `"Treasures x %{n}"` renders "Treasures x 1"
  before the first claim and "Treasures x 2" after it.

  Resolved here, at the point a definition is paired with a player's row,
  because the definition is global and the count is not: writing the number
  into the stored title would show every player the same one.

  The number lands on the virtual `:counter` field and `%{n}` stays in the
  title, because the title is also a **msgid**: `GamendWeb.ContentText` looks
  the translation up by it and hands `n` to Gettext as a binding, so a German
  card reads "Schätze x 3" instead of falling back to English. Filling it in
  here would leave "Treasures x 3", which matches no msgid in any locale.
  Callers that render the title without translating it — the JSON API — call
  `render_counter/1` to collapse the placeholder.

  Non-repeat quests and titles without the placeholder pass through untouched,
  so this is invisible to everything that does not opt in.

  ## Counting from somewhere else

  `metadata["counter_start"]` and `metadata["counter_step"]` (both default 1)
  turn the run into a number: run `r` reads `start + step * (r - 1)`. A
  ladder that pays every 50 wins after 100 says "Wins × 150", "Wins × 200"
  with `start: 150, step: 50`. A non-repeat quest has one run, so its `%{n}`
  is its `counter_start` (`counter/1`): every step of a chain can share one
  title, "Wins × %{n}", and one msgid with it.
  """
  @spec resolve_counter(Quest.t(), QuestProgress.t() | nil) :: Quest.t()
  def resolve_counter(%Quest{reset: QuestReset.repeat()} = quest, progress) do
    if counter?(quest.title) or counter?(quest.description) do
      %{quest | counter: counter_number(quest, repetition(progress))}
    else
      quest
    end
  end

  def resolve_counter(%Quest{} = quest, _progress), do: quest

  @doc """
  The number `%{n}` stands for: the resolved counter, else the first run's
  (`counter_start`, or 1). An unresolved counter is the anonymous catalog,
  which pairs no row: the run a visitor would start.
  """
  @spec counter(Quest.t()) :: integer()
  def counter(%Quest{counter: counter}) when is_integer(counter), do: counter
  def counter(%Quest{} = quest), do: counter_number(quest, 1)

  @doc """
  The quest with `%{n}` replaced by its resolved counter, untranslated.

  For consumers that emit the stored string as-is. Anything that translates
  interpolates through Gettext instead, so the placeholder survives long
  enough to be looked up. An unresolved counter reads as the first run
  (`counter/1`).
  """
  @spec render_counter(Quest.t()) :: Quest.t()
  def render_counter(%Quest{} = quest) do
    n = counter(quest)

    %{
      quest
      | title: fill_counter(quest.title, n),
        description: fill_counter(quest.description, n)
    }
  end

  # Run `run` (1-based) as the number the card shows.
  defp counter_number(%Quest{metadata: metadata}, run) do
    start = counter_setting(metadata, "counter_start")
    step = counter_setting(metadata, "counter_step")
    start + step * (run - 1)
  end

  defp counter_setting(%{} = metadata, key) do
    case Map.get(metadata, key) do
      value when is_integer(value) and value >= 0 -> value
      _ -> 1
    end
  end

  defp counter_setting(_metadata, _key), do: 1

  # The run the player is on, 1-based: a row that has never been claimed is
  # run 1. A claimed row that has not re-armed yet still reads as the run just
  # finished, so the card a player is looking at when they claim keeps its
  # number instead of jumping forward under them.
  defp repetition(nil), do: 1

  defp repetition(%QuestProgress{claim_count: count, status: status}) do
    claimed = count || 0
    if status == QuestStatus.claimed(), do: max(claimed, 1), else: claimed + 1
  end

  defp counter?(value) when is_binary(value), do: String.contains?(value, @counter_placeholder)
  defp counter?(_value), do: false

  defp fill_counter(value, n) when is_binary(value),
    do: String.replace(value, @counter_placeholder, Integer.to_string(n))

  defp fill_counter(value, _n), do: value

  @doc """
  Re-open `repeat` quests whose reward was paid but which never re-armed.

  Only reachable by crashing between the grant and the re-arm. Healing on read
  keeps that window from stranding a player on a quest that will never come
  back, without a job that has to be running for the feature to work.
  """
  @spec rearm_repeat_quests(keyword()) :: non_neg_integer()
  def rearm_repeat_quests(opts \\ []) do
    repeat =
      active_quests() |> Enum.filter(&(&1.reset == QuestReset.repeat())) |> Map.new(&{&1.key, &1})

    if repeat == %{} do
      0
    else
      now = DateTime.utc_now(:second)
      repeat_keys = Map.keys(repeat)

      query =
        from p in QuestProgress,
          where:
            p.quest_key in ^repeat_keys and p.status == ^QuestStatus.claimed() and
              not is_nil(p.rewards_granted_at),
          select: {p.id, p.quest_key}

      query =
        case Keyword.get(opts, :user_id) do
          nil -> query
          user_id -> where(query, [p], p.user_id == ^user_id)
        end

      # Row by row, not one UPDATE: each keeps what it banked past the run
      # just paid (`rearm/4`), which a blanket reset would wipe.
      query
      |> Repo.all()
      # A claim re-arming the same row at once wins or loses the version race;
      # the loser's re-read finds it re-armed and stops (`:noop`).
      |> Enum.count(fn {id, key} ->
        match?({:rearmed, _}, rearm(repeat[key], id, now, @advance_attempts))
      end)
    end
  end

  # A `repeat` quest claims the SAME row more than once, so the row id alone
  # would make every claim after the first look like a duplicate and pay
  # nothing at all — silently, since a deduped grant is a success.
  #
  # The first claim keeps the ORIGINAL key shape. Anything else would change the
  # key for rows already claimed but mid-grant at deploy time, and
  # `recover_pending_rewards` would retry them against a key the first attempt
  # never wrote — paying a second time for work already done.
  defp reward_idempotency_key(%QuestProgress{claim_count: n} = progress, index)
       when is_integer(n) and n > 0 do
    "quest:#{progress.id}:#{n}:#{index}"
  end

  defp reward_idempotency_key(progress, index), do: "quest:#{progress.id}:#{index}"

  defp claimable(nil), do: {:error, :not_completed}
  defp claimable(%QuestProgress{status: QuestStatus.active()}), do: {:error, :not_completed}
  defp claimable(%QuestProgress{status: QuestStatus.claimed()}), do: {:error, :already_claimed}
  defp claimable(%QuestProgress{status: QuestStatus.completed()} = progress), do: {:ok, progress}

  defp run_before_claim(user_id, quest, progress, opts) do
    if Keyword.get(opts, :skip_hooks, false) do
      :ok
    else
      case Gamend.Hooks.internal_call(:before_quest_claim, [user_id, quest, progress]) do
        {:ok, _} -> :ok
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # "quest_reward:<quest key>" so the wallet's transactions table names the
  # quest a payout came from — a treasure find and a daily-city visit used to
  # be indistinguishable rows. Sliced to the ledgers' 64-char reason cap.
  defp quest_reward_reason(%{key: key}) when is_binary(key) and key != "" do
    String.slice("quest_reward:" <> key, 0, 64)
  end

  defp quest_reward_reason(_quest), do: "quest_reward"

  # The single conditional UPDATE is the exactly-once gate: only one caller
  # ever sees the completed → claimed transition succeed.
  #
  # It claims the run this caller read, not whichever run the row holds now:
  # the payout's idempotency key comes from `claim_count`. Matching on status
  # alone let a second, concurrent claim of a repeat quest pass after the first
  # had paid and re-armed onto a banked run — it then paid with the first
  # run's key, the ledger dropped it as a replay, and the banked run was spent
  # unpaid. The row answered is the one written, so the key is the claimed one.
  defp transition_to_claimed(progress, now) do
    from(p in QuestProgress,
      where:
        p.id == ^progress.id and p.status == ^QuestStatus.completed() and
          p.claim_count == ^progress.claim_count
    )
    |> Repo.compare_and_set(
      set: [status: QuestStatus.claimed(), claimed_at: now, updated_at: now],
      inc: [lock_version: 1]
    )
    |> case do
      {:ok, claimed} ->
        evict_claimable(claimed.user_id)
        {:ok, claimed}

      {:error, :precondition_failed} ->
        {:error, :already_claimed}
    end
  end

  # Grants run post-transition with per-entry idempotency keys; a partial
  # failure leaves rewards_granted_at unset so recovery can retry safely.
  #
  defp grant_rewards(user_id, quest, progress) do
    reason = quest_reward_reason(quest)

    results =
      quest.rewards
      |> Enum.with_index()
      |> Enum.map(fn {reward, index} ->
        key = reward_idempotency_key(progress, index)

        result =
          case reward.type do
            RewardType.currency() ->
              Gamend.Economy.grant(user_id, reward.code, reward.amount,
                reason: reason,
                idempotency_key: key
              )

            RewardType.item() ->
              Gamend.Inventory.grant_item(user_id, reward.code, reward.amount,
                reason: reason,
                idempotency_key: key
              )
          end

        {reward, result}
      end)

    failed =
      Enum.filter(results, fn
        {_reward, {:ok, _}} -> false
        {_reward, _} -> true
      end)

    if failed == [] do
      now = DateTime.utc_now(:second)

      from(p in QuestProgress, where: p.id == ^progress.id)
      |> Repo.update_all(set: [rewards_granted_at: now, updated_at: now], inc: [lock_version: 1])
    else
      Enum.each(failed, fn {reward, error} ->
        Logger.error(
          "quest reward grant failed (quest=#{quest.key} user=#{user_id} " <>
            "reward=#{reward.type}:#{reward.code}): #{inspect(error)}"
        )
      end)
    end

    Enum.map(results, fn {reward, _} -> reward end)
  end

  @doc """
  Re-runs reward grants for rows that claimed but never finished granting
  (e.g. the process died mid-grant). Safe to run anywhere, any time — the
  per-entry idempotency keys dedupe. Pass `:user_id` to heal one user (done
  lazily when they list their quests). Returns the number of rows retried.
  """
  @spec recover_pending_rewards(keyword()) :: non_neg_integer()
  def recover_pending_rewards(opts \\ []) do
    cutoff = DateTime.add(DateTime.utc_now(:second), -@reward_retry_grace_s)

    query =
      from p in QuestProgress,
        where:
          p.status == ^QuestStatus.claimed() and is_nil(p.rewards_granted_at) and
            p.claimed_at < ^cutoff,
        limit: 100

    query =
      case Keyword.get(opts, :user_id) do
        nil -> query
        user_id -> where(query, [p], p.user_id == ^user_id)
      end

    rows = Repo.all(query)

    Enum.each(rows, fn progress ->
      case get_quest_by_key(progress.quest_key) do
        nil -> :ok
        quest -> grant_rewards(progress.user_id, quest, progress)
      end
    end)

    length(rows)
  end

  # ---------------------------------------------------------------------------
  # Player reads
  # ---------------------------------------------------------------------------

  @doc """
  Every member of a group, with the viewer's progress — what a UI shows when the
  player opens the one entry the group collapsed into.

  Ordered by `sort_order` like any list; a group has no tiers, so there is
  nothing locked and nothing to number. Members the quest
  list would not show this viewer (out of window, prerequisite unmet) are left
  out too, so the count on the collapsed entry matches what opening it reveals.

  Returns `[]` for a group key nothing carries.
  """
  @spec group(user_id() | nil, String.t()) ::
          [%{quest: Quest.t(), progress: QuestProgress.t() | nil, claimable: boolean()}]
  def group(user_id, group_key) when is_binary(group_key) and group_key != "" do
    now = DateTime.utc_now(:second)

    candidates = Enum.filter(active_quests(), &(&1.group_key == group_key))
    rows = chain_progress(user_id, candidates)
    waiting = rows |> Map.values() |> oldest_waiting()

    # Out of its window, a member still shows while a run of it waits, as on
    # the list.
    members =
      Enum.filter(candidates, &(within_window?(&1, now) or Map.has_key?(waiting, &1.key)))

    done_prereqs = done_prerequisites(user_id, Enum.map(members, & &1.prerequisite_quest_key))

    members
    |> Enum.filter(&visible_to_user?(&1, nil, done_prereqs))
    |> Enum.map(fn quest ->
      progress = card_progress(waiting, rows, quest, clock(user_id, now))

      %{
        quest: resolve_counter(quest, progress),
        progress: progress,
        claimable: progress != nil and progress.status == QuestStatus.completed()
      }
    end)
  end

  def group(_user_id, _group_key), do: []

  # Every period's rows, so a reader can take each member's current period —
  # the same window the quest list uses — and any finished run still waiting
  # for its claim (`card_progress/4`). `done_prerequisites/2` is deliberately
  # not reused here: it spans all periods, which is the unlock rule, and that
  # distinction matters — a tier can be unlocked (prereq done once, ever)
  # while its own current-period progress starts empty.
  defp chain_progress(nil, _members), do: %{}

  defp chain_progress(user_id, members) do
    keys = Enum.map(members, & &1.key)

    from(p in QuestProgress, where: p.user_id == ^user_id and p.quest_key in ^keys)
    |> Repo.all()
    |> Map.new(fn p -> {{p.quest_key, p.period_key}, p} end)
  end

  # Both walks stop on a key already seen, not at a hop count. A number cannot
  # tell a cycle from a long chain: capped at 20, the 52 unit quests split into
  # three "chains" and every tier past the cap sorted equal. A seen-set
  # terminates on a real cycle and leaves an honest chain alone at any length.
  # The seen-set is a plain map, like its counterpart on the quests page: a
  # MapSet accumulator threaded through a private recursive function reads to
  # dialyzer as an opaque term crossing a boundary it cannot check.
  defp walk_to_root(key, prereq_by_key, seen \\ %{}) do
    case Map.get(prereq_by_key, key) do
      nil ->
        key

      prereq ->
        if Map.has_key?(seen, prereq),
          do: key,
          else: walk_to_root(prereq, prereq_by_key, Map.put(seen, key, true))
    end
  end

  defp chain_hops(key, prereq_by_key, hops, seen \\ %{}) do
    case Map.get(prereq_by_key, key) do
      nil ->
        hops

      prereq ->
        if Map.has_key?(seen, prereq),
          do: hops,
          else: chain_hops(prereq, prereq_by_key, hops + 1, Map.put(seen, key, true))
    end
  end

  @doc """
  Lists quests as seen by one user: active definitions in-window with the
  user's current-period progress and a claimable flag.

  Hidden quests are listed but carry no details until earned (callers obscure
  them). Chain quests only appear once their prerequisite is met. Grouped
  quests collapse to one entry carrying `:group_size` and `collapsed: true`;
  the members of a group listed in full carry the size alone.

  ## Options
  - `:category` — filter by category
  - `:group` — expand this one group's members; every other group stays
    collapsed
  - `:drop_groups` — group keys to leave out entirely, collapsed or not: what
    a page with a selector over some groups does with the ones not picked
  - `:status` — `"in_progress"` (not yet completed), `"claimable"`
    (completed, waiting to be claimed) or `"done"` (completed or claimed)
  - `:page` / `:page_size`
  """
  @spec list_user_quests(user_id(), keyword()) ::
          [%{quest: Quest.t(), progress: QuestProgress.t() | nil, claimable: boolean()}]
  def list_user_quests(user_id, opts \\ []) when is_binary(user_id) do
    heal(user_id)

    user_id
    |> visible_quests(DateTime.utc_now(:second), opts)
    |> page_slice(opts)
  end

  @doc "Count of quests visible to the user (same filters as `list_user_quests/2`)."
  @spec count_user_quests(user_id(), keyword()) :: non_neg_integer()
  def count_user_quests(user_id, opts \\ []) when is_binary(user_id) do
    now = DateTime.utc_now(:second)
    length(visible_quests(user_id, now, opts))
  end

  @doc """
  What a quest page draws, from one read of the user's progress: `:entries`,
  the page `list_user_quests/2` returns for these `opts`; `:total`, what
  `count_user_quests/2` counts for them; `:categories`, what
  `visible_categories/1` lists (the tabs, so every filter but none). The three
  separately read the same rows three times.
  """
  @spec user_quest_page(user_id(), keyword()) :: %{
          entries: [%{quest: Quest.t(), progress: QuestProgress.t() | nil, claimable: boolean()}],
          total: non_neg_integer(),
          categories: [String.t()]
        }
  def user_quest_page(user_id, opts \\ []) when is_binary(user_id) do
    heal(user_id)

    state = user_state(user_id, DateTime.utc_now(:second))
    entries = visible_entries(state, opts)

    %{
      entries: page_slice(entries, opts),
      total: length(entries),
      categories: state |> visible_entries([]) |> Enum.map(& &1.quest) |> category_names()
    }
  end

  # Healing on read (see `recover_pending_rewards/1`, `rearm_repeat_quests/1`):
  # done where a player lists their quests.
  defp heal(user_id) do
    _ = recover_pending_rewards(user_id: user_id)
    _ = rearm_repeat_quests(user_id: user_id)
    :ok
  end

  defp page_slice(entries, opts) do
    page = max(Keyword.get(opts, :page, 1), 1)
    page_size = min(max(Keyword.get(opts, :page_size, 25), 1), 200)

    entries
    |> Enum.drop((page - 1) * page_size)
    |> Enum.take(page_size)
  end

  @doc """
  The categories that actually have something behind them for this viewer.

  Derived from the same visibility rule as `list_user_quests/2` rather than
  from every definition: a chain's later tiers are hidden until unlocked, so
  listing their category gives a tab that opens onto nothing. Pass `nil` for
  the signed-out catalog.
  """
  @spec visible_categories(user_id() | nil) :: [String.t()]
  def visible_categories(user_id \\ nil)

  def visible_categories(nil) do
    now = DateTime.utc_now(:second)

    catalog()
    |> Enum.filter(&(within_window?(&1, now) and is_nil(&1.prerequisite_quest_key)))
    |> host_visible(nil)
    |> category_names()
  end

  def visible_categories(user_id) when is_binary(user_id) do
    user_id
    |> visible_quests(DateTime.utc_now(:second), [])
    |> Enum.map(& &1.quest)
    |> category_names()
  end

  defp category_names(quests) do
    quests |> Enum.map(& &1.category) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort()
  end

  @doc """
  The groups this viewer's quests fall into, as `%{key, title}` in the order
  the list would show them — what a group selector offers. `title` is the
  stored `group_title` (the first member's when they disagree), untranslated,
  like every other stored string here. `category` narrows it the way the list
  filter does; `nil` is the signed-out catalog.
  """
  @spec groups(user_id() | nil, String.t() | nil) :: [%{key: String.t(), title: String.t()}]
  def groups(user_id, category \\ nil) do
    now = DateTime.utc_now(:second)

    active_quests()
    |> Enum.filter(fn q ->
      is_binary(q.group_key) and within_window?(q, now) and category in [nil, q.category]
    end)
    |> host_visible(user_id)
    |> Enum.uniq_by(& &1.group_key)
    |> Enum.map(&%{key: &1.group_key, title: &1.group_title || &1.group_key})
  end

  @doc """
  The host's say on which quest definitions one viewer may see at all — a
  premium-only daily, a quest for a country the player has not unlocked. Set
  `config :gamend_core, :quest_visibility_filter, {Module, :function}`; it is
  called as `function(user_id | nil, [Quest.t()])` and returns the quests to
  keep. Applied to every per-user listing (`list_user_quests/2`,
  `count_user_quests/2`, `visible_categories/1`) and to the signed-out catalog
  with `nil`. Progress is NOT filtered: an event still advances a quest the
  viewer cannot see, so a player who gains access later finds it where they
  left it; veto the claim in `before_quest_claim` if that must not pay.
  """
  @spec host_visible([Quest.t()], user_id() | nil) :: [Quest.t()]
  def host_visible(quests, user_id) do
    case Application.get_env(:gamend_core, :quest_visibility_filter) do
      {mod, fun} when is_atom(mod) and is_atom(fun) -> apply(mod, fun, [user_id, quests])
      _ -> quests
    end
  end

  @doc """
  Why this viewer cannot claim this quest yet, as a short label to draw — or
  `nil` when they can. Set `config :gamend_core, :quest_lock_filter,
  {Module, :function}`; it is called as `function(user_id | nil, Quest.t())`.

  The display counterpart of `before_quest_claim`. A quest can be worth showing
  and still not claimable — a premium tier a player has not bought is an offer,
  and hiding it means only the people who already took the offer ever see it.
  `host_visible/2` cannot express that: it keeps a quest or drops it, and
  `hidden` is a column, the same for everyone, that draws "???" over the very
  title the offer is made of.

  A label here changes nothing about what pays: the veto in `before_quest_claim`
  is still the authority, and a lock filter that disagrees with it only makes
  the page lie. Return the reason from the same condition the veto tests.
  """
  @spec host_lock_label(Quest.t(), user_id() | nil) :: String.t() | nil
  def host_lock_label(quest, user_id) do
    case Application.get_env(:gamend_core, :quest_lock_filter) do
      {mod, fun} when is_atom(mod) and is_atom(fun) ->
        normalize_lock_label(apply(mod, fun, [user_id, quest]))

      _ ->
        nil
    end
  end

  # A host returning "" (or anything but a binary) means "not locked": an empty
  # badge is worse than none, and it is the shape a stubbed filter returns.
  defp normalize_lock_label(label) when is_binary(label) do
    case String.trim(label) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_lock_label(_label), do: nil

  @doc """
  A line about this viewer's own standing on this quest, drawn under its
  description — or `nil`: a label (its own punctuation, a locale's) and the
  things it names, each with a flag if it has one. Set `config :gamend_core,
  :quest_note, {Module, :function}`; it is called as `function(user_id | nil,
  Quest.t())`.

  A description is one text for everyone, translated once. A quest counted
  across things the player chooses ("Pass every level of a language") says
  what to do and cannot say which ones are done; only the host knows.
  """
  @spec host_note(Quest.t(), user_id() | nil) :: note() | nil
  def host_note(quest, user_id) do
    case Application.get_env(:gamend_core, :quest_note) do
      {mod, fun} when is_atom(mod) and is_atom(fun) ->
        normalize_note(apply(mod, fun, [user_id, quest]))

      _ ->
        nil
    end
  end

  @typedoc "A host's line under a quest's description (`host_note/2`)."
  @type note :: %{
          label: String.t(),
          items: [%{required(:name) => String.t(), optional(:flag) => String.t() | nil}]
        }

  # A note naming nothing is no note.
  defp normalize_note(%{label: label, items: [_ | _]} = note) when is_binary(label), do: note
  defp normalize_note(_note), do: nil

  @doc """
  Where this viewer goes to work on this quest: `{label, path}`, a button's
  words (already in the reader's language) and a path on this site, or `nil`.
  Set `config :gamend_core, :quest_action, {Module, :function}`; it is called
  as `function(user_id | nil, Quest.t())`.

  The quests page makes the whole card a link to it, with a button of that
  label, whenever there is nothing to claim: before the quest is done, the way
  to do it, and after it is claimed, the way back to more of it. A quest only
  says what to do ("Visit 20 cities"), never where, and only the host knows
  its own pages, as with a board (`Gamend.Leaderboards.host_action/2`).

  A path starts with one `/` (`"/games"`); a URL or `"//…"` is dropped, and
  so is an empty label. The page keeps the reader's locale prefix on it.
  """
  @spec host_action(Quest.t(), user_id() | nil) :: {String.t(), String.t()} | nil
  def host_action(quest, user_id) do
    case Application.get_env(:gamend_core, :quest_action) do
      {mod, fun} when is_atom(mod) and is_atom(fun) ->
        normalize_action(apply(mod, fun, [user_id, quest]))

      _ ->
        nil
    end
  end

  # Same leniency as the lock label: a host answering nonsense means "no
  # link", never a broken one or one off the site.
  defp normalize_action({label, "/" <> rest = path}) when is_binary(label) and label != "" do
    if String.starts_with?(rest, ["/", "\\"]), do: nil, else: {label, path}
  end

  defp normalize_action(_action), do: nil

  # Definitions are few (capped by max_quests) and cached, so visibility and
  # pagination are resolved in memory; the user's rows come from one query.
  defp visible_quests(user_id, now, opts) do
    user_id |> user_state(now) |> visible_entries(opts)
  end

  # Every definition this viewer may see now, and their rows from ONE query:
  # this period's row of each, every completed one still waiting for its
  # claim, and the done rows of any prerequisite (of any
  # period, and whether or not the prerequisite itself is still listed).
  # `visible_entries/2` filters it in memory, so one read serves a page, its
  # count and its category tabs. The host filter is per quest
  # (`host_visible/2`), so applying it before the category filter is the same.
  defp user_state(user_id, now) do
    # Out of its window a quest still lists while a run of it waits (a
    # finished run never expires, see "Claiming"), so the window is applied
    # after the read, which fetches those runs too.
    candidates = host_visible(active_quests(), user_id)
    candidate_keys = Enum.map(candidates, & &1.key)
    clock = clock(user_id, now)
    periods = current_period_keys(clock)

    prereq_keys =
      candidates
      |> Enum.map(& &1.prerequisite_quest_key)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    rows =
      from(p in QuestProgress,
        where:
          p.user_id == ^user_id and
            ((p.quest_key in ^candidate_keys and
                (p.period_key in ^periods or p.status == ^QuestStatus.completed())) or
               (p.quest_key in ^prereq_keys and p.status in ^@statuses_done))
      )
      |> Repo.all()

    # Each quest's oldest finished run still waiting for its claim, any
    # period: what its card stands for until claimed, then the next
    # (`claim/2` pays in the same order).
    waiting = rows |> Enum.filter(&(&1.quest_key in candidate_keys)) |> oldest_waiting()

    quests =
      Enum.filter(candidates, &(within_window?(&1, now) or Map.has_key?(waiting, &1.key)))

    keys = Enum.map(quests, & &1.key)

    %{
      quests: quests,
      now: now,
      clock: clock,
      waiting: waiting,
      rows:
        for(
          p <- rows,
          p.quest_key in keys and p.period_key in periods,
          into: %{},
          do: {{p.quest_key, p.period_key}, p}
        ),
      done_prereqs:
        for(
          p <- rows,
          p.quest_key in prereq_keys and p.status in @statuses_done,
          into: MapSet.new(),
          do: p.quest_key
        )
    }
  end

  defp oldest_waiting(rows) do
    rows
    |> Enum.filter(&(&1.status == QuestStatus.completed()))
    |> Enum.sort_by(&{&1.completed_at && DateTime.to_unix(&1.completed_at), &1.period_key})
    |> Enum.reduce(%{}, fn p, acc -> Map.put_new(acc, p.quest_key, p) end)
  end

  defp card_progress(waiting, rows, quest, now) do
    Map.get(waiting, quest.key) || Map.get(rows, {quest.key, period_key(quest, now)})
  end

  defp visible_entries(
         %{quests: quests, clock: clock, rows: rows, waiting: waiting, done_prereqs: done},
         opts
       ) do
    category = Keyword.get(opts, :category)
    drop = Keyword.get(opts, :drop_groups, [])
    status = Keyword.get(opts, :status)

    quests = Enum.filter(quests, &(category in [nil, &1.category] and &1.group_key not in drop))
    prereq_by_key = Map.new(quests, &{&1.key, &1.prerequisite_quest_key})

    quests
    |> Enum.map(fn quest ->
      progress = card_progress(waiting, rows, quest, clock)

      %{
        quest: resolve_counter(quest, progress),
        progress: progress,
        claimable: progress != nil and progress.status == QuestStatus.completed()
      }
    end)
    |> Enum.filter(fn %{quest: quest, progress: progress} ->
      visible_to_user?(quest, progress, done)
    end)
    |> collapse_chains(prereq_by_key)
    |> collapse_groups(Keyword.get(opts, :group))
    |> Enum.filter(&matches_status?(&1, status))
  end

  # One entry per group, carrying `:group_size` so a UI can say "and 51 more"
  # and `collapsed: true`, which is what tells a card it stands for the group.
  # `opened` lists that one group's members in full — the same size, not
  # collapsed; the rest stay behind the member worth acting on (claimable
  # first, then furthest along).
  defp collapse_groups(entries, opened) do
    # First-appearance order, so a group lands where its best member sorted.
    # chunk_by would only catch members sort_order happened to make adjacent.
    members_by_key = Enum.group_by(entries, fn %{quest: q} -> q.group_key end)

    entries
    |> Enum.map(fn %{quest: q} -> q.group_key end)
    |> Enum.uniq()
    |> Enum.flat_map(fn
      nil ->
        Map.get(members_by_key, nil, [])

      key ->
        members = Map.fetch!(members_by_key, key)
        size = length(members)

        if key == opened do
          Enum.map(members, &Map.put(&1, :group_size, size))
        else
          [
            members
            |> group_representative()
            |> Map.put(:group_size, size)
            |> Map.put(:collapsed, true)
          ]
        end
    end)
  end

  defp group_representative(members) do
    Enum.max_by(members, fn %{progress: progress, claimable: claimable} ->
      {if(claimable, do: 1, else: 0), objective_total(progress)}
    end)
  end

  defp objective_total(%QuestProgress{objective_progress: counts}) when is_map(counts) do
    counts |> Map.values() |> Enum.filter(&is_integer/1) |> Enum.sum()
  end

  defp objective_total(_progress), do: 0

  # One entry per chain: the earliest tier waiting for its claim, else the
  # earliest the player can still act on (in progress). Only claiming advances
  # the card to the next tier; once every tier is claimed the final one stands
  # for the chain. Without this, a finished tier and its unlocked successor
  # listed side by side and the chain appeared twice.
  #
  # Claimable first because a chain can have a gap: a tier claimed out of order
  # (a ladder re-seeded with new steps under old rows) unlocks its successor,
  # which counts and finishes while an earlier tier is still in progress. The
  # earliest unclaimed tier would stand for the chain, and the finished one,
  # counted by `claimable_count/1`, could never be claimed from the list.
  defp collapse_chains(entries, prereq_by_key) do
    representatives =
      entries
      |> Enum.group_by(fn %{quest: quest} -> walk_to_root(quest.key, prereq_by_key) end)
      |> Map.new(fn {root, group} ->
        ordered =
          Enum.sort_by(group, fn %{quest: quest} ->
            chain_hops(quest.key, prereq_by_key, 0)
          end)

        representative =
          Enum.find(ordered, & &1.claimable) ||
            Enum.find(ordered, &(not claimed_entry?(&1))) || List.last(ordered)

        {root, representative.quest.key}
      end)

    Enum.filter(entries, fn %{quest: quest} ->
      representatives[walk_to_root(quest.key, prereq_by_key)] == quest.key
    end)
  end

  defp claimed_entry?(%{progress: progress}),
    do: progress != nil and progress.status == QuestStatus.claimed()

  defp matches_status?(_entry, nil), do: true

  defp matches_status?(%{progress: progress}, QuestFilter.in_progress()),
    do: progress == nil or progress.status == QuestStatus.active()

  defp matches_status?(%{claimable: claimable}, QuestFilter.claimable()), do: claimable

  defp matches_status?(%{progress: progress}, QuestFilter.done()),
    do: progress != nil and progress.status in @statuses_done

  defp matches_status?(_entry, _status), do: true

  # Hidden quests are listed but obscured by the serializer until earned, as
  # teasers — a locked prerequisite, by
  # contrast, hides the quest outright, and so does a code-only quest with no
  # row: only a code can start it, so the list has nothing to offer until then.
  defp visible_to_user?(%Quest{code_only: true}, nil, _done_prereqs), do: false

  defp visible_to_user?(quest, _progress, done_prereqs) do
    is_nil(quest.prerequisite_quest_key) or quest.prerequisite_quest_key in done_prereqs
  end

  @doc """
  A user's completed quests, newest first — the public-profile view
  ("their achievements"). Hidden quests appear once earned.

  ## Options
  - `:category` — filter by category (a profile typically wants `"achievement"`)
  - `:page` / `:page_size`
  """
  @spec list_user_completions(user_id(), keyword()) ::
          [%{quest: Quest.t(), progress: QuestProgress.t()}]
  def list_user_completions(user_id, opts \\ []) when is_binary(user_id) do
    completions_query(user_id, opts)
    |> order_by([p], desc: p.completed_at)
    |> paginate(opts)
    |> select([p, q], {p, q})
    |> Repo.all()
    |> Enum.map(fn {progress, quest} ->
      %{quest: resolve_counter(quest, progress), progress: progress}
    end)
  end

  @doc "Count of a user's completed quests (same filters as `list_user_completions/2`)."
  @spec count_user_completions(user_id(), keyword()) :: non_neg_integer()
  def count_user_completions(user_id, opts \\ []) when is_binary(user_id) do
    Repo.aggregate(completions_query(user_id, opts), :count)
  end

  defp completions_query(user_id, opts) do
    query =
      from p in QuestProgress,
        join: q in Quest,
        on: q.key == p.quest_key,
        where: p.user_id == ^user_id and p.status in ^@statuses_done and q.active == true

    case Keyword.get(opts, :category) do
      nil -> query
      category -> where(query, [p, q], q.category == ^category)
    end
  end

  @doc """
  Claims waiting for a user (badge count): every finished run of an active
  quest not yet claimed, whatever period it finished in, and each run a
  `repeat` row banked. Kept per user and evicted by every write that moves
  it (`claimable_key/1`), so a navbar may ask it on every page. For showing:
  a claim is decided by its own write, never by this count.
  """
  @spec claimable_count(user_id()) :: non_neg_integer()
  def claimable_count(user_id) when is_binary(user_id) do
    Gamend.Cache.cached(claimable_key(user_id), [ttl: Gamend.Cache.ttl()], fn ->
      read_claimable_count(user_id)
    end)
  end

  defp read_claimable_count(user_id) do
    quests = Map.new(active_quests(), &{&1.key, &1})

    from(p in QuestProgress,
      where: p.user_id == ^user_id and p.status == ^QuestStatus.completed(),
      select: {p.quest_key, p.objective_progress}
    )
    |> Repo.all()
    |> Enum.reduce(0, fn {key, counts}, total ->
      case Map.get(quests, key) do
        nil -> total
        %Quest{reset: QuestReset.repeat()} = quest -> total + max(runs_finished(counts, quest), 1)
        %Quest{} -> total + 1
      end
    end)
  end

  @doc "Get a user's progress row for a quest's current period."
  @spec get_progress(user_id(), String.t()) :: QuestProgress.t() | nil
  def get_progress(user_id, quest_key)
      when is_binary(user_id) and is_binary(quest_key) do
    case get_quest_by_key(quest_key) do
      nil ->
        nil

      quest ->
        period_key = period_key(quest, clock(user_id, DateTime.utc_now(:second)))
        Repo.get_by(QuestProgress, user_id: user_id, quest_key: quest_key, period_key: period_key)
    end
  end

  # ---------------------------------------------------------------------------
  # Admin progress operations
  # ---------------------------------------------------------------------------

  @doc """
  Lists progress rows (admin viewer).

  ## Options
  - `:user_id` — exact UUID or username/display-name substring
  - `:quest_key`, `:status`
  - `:page` / `:page_size`
  """
  @spec list_progress(keyword()) :: [QuestProgress.t()]
  def list_progress(opts \\ []) do
    progress_query(opts)
    |> order_by([p], desc: p.updated_at, desc: p.id)
    |> paginate(opts)
    |> preload(:user)
    |> Repo.all()
  end

  @doc "Count progress rows (same filters as `list_progress/1`)."
  @spec count_progress(keyword()) :: non_neg_integer()
  def count_progress(opts \\ []) do
    Repo.aggregate(progress_query(opts), :count, :id)
  end

  defp progress_query(opts) do
    QuestProgress
    |> Gamend.Query.filter_user(Keyword.get(opts, :user_id))
    |> maybe_filter_quest_key(Keyword.get(opts, :quest_key))
    |> maybe_filter_status(Keyword.get(opts, :status))
  end

  defp maybe_filter_quest_key(query, nil), do: query
  defp maybe_filter_quest_key(query, key), do: where(query, [p], p.quest_key == ^key)

  defp maybe_filter_status(query, nil), do: query
  defp maybe_filter_status(query, status), do: where(query, [p], p.status == ^status)

  @doc """
  Force-complete a quest for a user (admin grant): every objective jumps to
  its target and the normal completion side effects fire (hooks, auto-claim).
  """
  @spec admin_complete(user_id(), String.t()) ::
          {:ok, QuestProgress.t()} | {:error, term()}
  def admin_complete(user_id, quest_key)
      when is_binary(user_id) and is_binary(quest_key) do
    case get_quest_by_key(quest_key) do
      nil ->
        {:error, :quest_not_found}

      quest ->
        now = DateTime.utc_now(:second)
        period_key = period_key(quest, clock(user_id, now))

        full =
          quest.objectives
          |> Enum.with_index()
          |> Map.new(fn {objective, index} -> {Integer.to_string(index), objective.target} end)

        result = do_admin_complete(user_id, quest, period_key, full, now, @advance_attempts)

        case result do
          {:ok, progress} ->
            on_completed(user_id, quest, progress)
            {:ok, progress}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  # Racing a player's own event on the same row is the ordinary case here — an
  # admin grant lands while the player is playing — so this takes the same
  # optimistic lock the advance path does: the advance path holds no advisory
  # lock to take.
  defp do_admin_complete(user_id, quest, period_key, full, now, attempts_left) do
    progress =
      Repo.get_by(QuestProgress,
        user_id: user_id,
        quest_key: quest.key,
        period_key: period_key
      )

    outcome =
      case progress do
        %QuestProgress{status: status} when status in @statuses_done ->
          {:error, :already_completed}

        %QuestProgress{} = progress ->
          changeset =
            progress
            |> QuestProgress.changeset(%{
              objective_progress: full,
              status: QuestStatus.completed(),
              completed_at: now
            })
            |> Ecto.Changeset.optimistic_lock(:lock_version)

          try do
            Repo.update(changeset)
          rescue
            Ecto.StaleEntryError -> :stale
          end

        nil ->
          %QuestProgress{}
          |> QuestProgress.changeset(%{
            user_id: user_id,
            quest_key: quest.key,
            period_key: period_key,
            objective_progress: full,
            status: QuestStatus.completed(),
            completed_at: now
          })
          |> Repo.insert()
          |> case do
            {:error, changeset} = error ->
              if unique_violation?(changeset), do: :stale, else: error

            ok ->
              ok
          end
      end

    case outcome do
      :stale when attempts_left > 1 ->
        do_admin_complete(user_id, quest, period_key, full, now, attempts_left - 1)

      :stale ->
        {:error, :contended}

      {:ok, progress} ->
        evict_claimable(user_id)
        {:ok, progress}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Delete a user's current-period progress row for a quest (admin reset)."
  @spec admin_reset(user_id(), String.t()) ::
          {:ok, QuestProgress.t() | :not_found} | {:error, term()}
  def admin_reset(user_id, quest_key)
      when is_binary(user_id) and is_binary(quest_key) do
    with %Quest{} = quest <- get_quest_by_key(quest_key),
         %QuestProgress{} = progress <- get_progress(user_id, quest_key),
         {:ok, deleted} <- Repo.delete(progress) do
      # The done marker would otherwise keep suppressing events for up to
      # its TTL; invalidate propagates the delete to every node's cache.
      Gamend.Cache.invalidate(done_marker_key(user_id, quest, DateTime.utc_now(:second)))
      evict_claimable(user_id)
      {:ok, deleted}
    else
      nil -> {:ok, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Claim on a user's behalf, skipping the `before_quest_claim` veto (admin)."
  @spec admin_claim(user_id(), String.t()) ::
          {:ok, %{progress: QuestProgress.t(), rewards: [map()]}} | {:error, term()}
  def admin_claim(user_id, quest_key) do
    claim(user_id, quest_key, skip_hooks: true)
  end

  # ---------------------------------------------------------------------------
  # Retention & stats
  # ---------------------------------------------------------------------------

  @doc """
  Deletes daily/weekly progress rows whose period ended more than
  `max_quest_period_history` days ago (called from `Gamend.Retention`).
  A completed row stays until it is claimed: a finished run never expires.
  """
  @spec prune_old_periods() :: non_neg_integer()
  def prune_old_periods do
    days = Gamend.Limits.get(:max_quest_period_history)
    cutoff = DateTime.add(DateTime.utc_now(:second), -days * 86_400)

    {count, _} =
      from(p in QuestProgress,
        where:
          p.period_key != ^PeriodKey.static() and p.status != ^QuestStatus.completed() and
            p.inserted_at < ^cutoff
      )
      |> Repo.delete_all_giving_way()

    count
  end

  @doc "Quest statistics for the admin dashboard."
  @spec dashboard_stats() :: map()
  def dashboard_stats do
    today_start = DateTime.utc_now(:second) |> DateTime.to_date() |> DateTime.new!(~T[00:00:00])

    completions_today =
      from(p in QuestProgress, where: p.completed_at >= ^today_start)
      |> Repo.aggregate(:count)

    claims_today =
      from(p in QuestProgress, where: p.claimed_at >= ^today_start)
      |> Repo.aggregate(:count)

    claimable_now =
      from(p in QuestProgress, where: p.status == ^QuestStatus.completed())
      |> Repo.aggregate(:count)

    %{
      definitions: Repo.aggregate(Quest, :count),
      active_definitions: from(q in Quest, where: q.active == true) |> Repo.aggregate(:count),
      completions_today: completions_today,
      claims_today: claims_today,
      claimable_now: claimable_now
    }
  end

  @doc "Per-status progress counts for one quest (admin completion funnel)."
  @spec funnel(String.t()) :: %{String.t() => non_neg_integer()}
  def funnel(quest_key) when is_binary(quest_key) do
    from(p in QuestProgress,
      where: p.quest_key == ^quest_key,
      group_by: p.status,
      select: {p.status, count(p.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  `funnel/1` for several quests in one query: `%{quest_key => funnel}`,
  `%{}` for a quest with no progress. The admin's quest list asked each of
  its 25 rows on its own.
  """
  @spec funnels([String.t()]) :: %{String.t() => %{String.t() => non_neg_integer()}}
  def funnels(quest_keys) when is_list(quest_keys) do
    counted =
      from(p in QuestProgress,
        where: p.quest_key in ^quest_keys,
        group_by: [p.quest_key, p.status],
        select: {p.quest_key, p.status, count(p.id)}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), fn {_key, status, count} -> {status, count} end)

    Map.new(quest_keys, &{&1, Map.new(Map.get(counted, &1, []))})
  end

  # ---------------------------------------------------------------------------
  # Period keys
  # ---------------------------------------------------------------------------

  @doc """
  The reset bucket a quest is in at `now`, on the date `now` carries (the
  server's clock, `Gamend.Clock.local/1`, or a player's own zone with
  `:quest_clock` `:player`; see "Resets").

  `"static"` when it never resets, else the current day (`"2026-07-22"`),
  ISO week (`"2026-W30"`), month (`"2026-07"`), or interval bucket
  (`"I14-1436"` — the 1436th 14-day window since the epoch). Derived purely
  from the clock, so a reset needs nothing to fire at midnight.
  """
  @spec period_key(Quest.t() | String.t(), DateTime.t()) :: String.t()
  def period_key(quest_or_reset, now)

  def period_key(%Quest{reset: QuestReset.interval(), reset_interval_days: days}, now)
      when is_integer(days) and days > 0 do
    "I#{days}-#{div(Date.diff(DateTime.to_date(now), ~D[1970-01-01]), days)}"
  end

  def period_key(%Quest{reset: reset}, now), do: period_key(reset, now)

  def period_key(QuestReset.daily(), now), do: now |> DateTime.to_date() |> Date.to_iso8601()

  def period_key(QuestReset.weekly(), now) do
    date = DateTime.to_date(now)
    {year, week} = :calendar.iso_week_number({date.year, date.month, date.day})

    "#{String.pad_leading(Integer.to_string(year), 4, "0")}-W#{String.pad_leading(Integer.to_string(week), 2, "0")}"
  end

  def period_key(QuestReset.monthly(), now) do
    date = DateTime.to_date(now)
    "#{date.year}-#{String.pad_leading(Integer.to_string(date.month), 2, "0")}"
  end

  def period_key(_reset, _now), do: PeriodKey.static()

  # The clock a player's periods are read on (see "Resets"): `now` on the
  # server's clock (`Gamend.Clock`), or with `:quest_clock` `:player` in the
  # player's own time zone (the server's when theirs is unknown), so
  # `period_key/2` takes that date. Never a timestamp: those stay on `now`.
  defp clock(nil, now), do: Clock.local(now)

  defp clock(user_id, now) do
    with :player <- Application.get_env(:gamend_core, :quest_clock, :server),
         zone when is_binary(zone) <- user_id |> Accounts.get_user() |> TimeZone.of() do
      TimeZone.local(zone, now)
    else
      _server -> Clock.local(now)
    end
  end

  # Every bucket the currently-active definitions can be in right now — used
  # to scope per-user progress queries without enumerating all resets.
  defp current_period_keys(now) do
    active_quests() |> Enum.map(&period_key(&1, now)) |> Enum.uniq() |> add_static()
  end

  defp add_static(keys),
    do: if(PeriodKey.static() in keys, do: keys, else: [PeriodKey.static() | keys])

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp paginate(query, opts), do: Gamend.Query.page(query, opts)

  defp normalize_params(attrs) when is_map(attrs), do: Gamend.Parse.string_keys(attrs)
end
