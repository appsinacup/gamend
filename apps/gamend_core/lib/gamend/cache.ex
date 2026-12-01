defmodule Gamend.Cache do
  @moduledoc """
  Application cache backed by Nebulex.

  This cache uses a 2-level (near-cache) topology via
  `Nebulex.Adapters.Multilevel`:

  - L1: local in-memory cache (`Gamend.Cache.L1`)
  - L2: either Redis (`Gamend.Cache.L2.Redis`) or a partitioned topology
    (`Gamend.Cache.L2.Partitioned`), selected via runtime config.
  """

  use Nebulex.Cache,
    otp_app: :gamend_core,
    adapter: Gamend.Cache.MultilevelAdapter

  alias Gamend.Cache.L1
  alias Gamend.Cache.MultilevelAdapter

  @doc """
  How long a cached entity is kept, in milliseconds (`cache.ttl_ms`). Every
  entity cache uses it; the few entries with a deliberate lifetime of their own
  (leaderboard records, analytics) do not.
  """
  @spec ttl() :: pos_integer()
  def ttl, do: max(Gamend.Settings.get(Gamend.Cache.Settings, :ttl_ms), 1)

  @doc """
  Cache-through helper: returns the cached value for `key`, or computes and
  caches the result of `fun`.

  Cached `nil` results are honored — `fun` only runs on a real cache miss.

  A fill is kept only if `key` was not invalidated while `fun` ran. A read
  that queries a row, then loses the CPU to a write that commits and evicts
  `key`, would otherwise cache the row as it was before the write, until the
  TTL: a revoked user, a spent balance. `invalidate/1` moves the key's
  generation (`generation/1`); the fill compares it before and after its put.

  Inside a transaction the cache is not used at all: `fun` runs, and its
  result is neither cached (the read may see a write a rollback undoes) nor
  taken from the cache. A read in a transaction is usually deciding a write,
  and a cached copy is up to a TTL old: `Accounts.get_user/1` gating a seat
  read a `lobby_id` that another request had already set.

  ## Options

  - `:ttl` — time-to-live in milliseconds
  - `:match` — `(result -> boolean)`, whether to cache a result (default: all)
  """
  @spec cached(term(), keyword(), (-> term())) :: term()
  def cached(key, opts \\ [], fun) when is_function(fun, 0) do
    if Gamend.Repo.in_transaction?(), do: fun.(), else: read_through(key, opts, fun)
  end

  defp read_through(key, opts, fun) do
    case fetch(key) do
      {:ok, value} ->
        value

      {:error, _miss_or_error} ->
        {match, opts} = Keyword.pop(opts, :match, fn _ -> true end)
        generation = generation(key)
        result = fun.()
        if match.(result), do: fill(key, generation, result, opts)
        result
    end
  end

  @doc """
  How many times `key` has been invalidated, as far as this node knows; read
  it before the query whose result `fill/4` caches.
  """
  @spec generation(term()) :: non_neg_integer()
  def generation(key), do: get!(generation_key(key)) || 0

  @doc """
  Caches `value` at `key` unless `key` was invalidated since `generation`
  was read. Put first, then compare, so an invalidation that lands between the
  two still removes the value.
  """
  @spec fill(term(), non_neg_integer(), term(), keyword()) :: :ok
  def fill(key, generation, value, opts \\ []) do
    _ = put(key, value, opts)
    if generation(key) != generation, do: _ = delete(key)
    :ok
  end

  @doc false
  # Kept well past any fill in flight; one that outlives it reads 0, which
  # differs from the count it started with unless that was 0 too.
  def bump_generation_local(key) do
    sync_local_counter(generation_key(key), default: 0, ttl: ttl() * 2)
  end

  @doc false
  def bump_version_local(key), do: sync_local_counter(key, default: 1)

  defp sync_local_counter(key, opts) do
    meta = Nebulex.Adapter.lookup_meta(get_dynamic_cache())

    if MultilevelAdapter.shared_l2?(meta) do
      _ = MultilevelAdapter.evict_local(meta, key)
    else
      _ = L1.incr(key, 1, opts)
    end

    :ok
  end

  defp bump_generation(key) do
    _ = incr(generation_key(key), 1, default: 0, ttl: ttl() * 2)
    :ok
  end

  defp generation_key(key), do: {__MODULE__, :generation, key}

  @invalidation_topic "cache:invalidate"

  @doc """
  Deletes `key` on this node (all cache levels) and broadcasts the deletion so
  every other app instance evicts the key from its local L1
  (see `Gamend.Cache.Sync`).

  Use this instead of `delete/1` whenever a stale read would be *incorrect*
  rather than merely briefly outdated — e.g. cached user structs that gate
  authentication (`token_version`) or account state (`is_activated`).
  """
  @spec invalidate(term()) :: :ok
  def invalidate(key) do
    evict(key)
    again_after_commit(fn -> evict(key) end)
  end

  defp evict(key) do
    # Generation first: a fill that puts after the delete then sees it moved.
    bump_generation(key)
    _ = delete(key)

    Phoenix.PubSub.broadcast(
      Gamend.PubSub,
      @invalidation_topic,
      {:cache_invalidate, key, Node.self()}
    )
  end

  # Inside a transaction, once more after it commits (`Gamend.AfterCommit`).
  # Until the commit a concurrent read still sees the old row and can cache it
  # back, on any node, where it would stay until the TTL. The first eviction
  # stays immediate so the transaction's own reads through the cache see its
  # writes.
  defp again_after_commit(fun) do
    if Gamend.AfterCommit.deferring?(), do: Gamend.AfterCommit.defer(fun)
    :ok
  end

  @doc """
  Increments the version counter at `key` and broadcasts the bump so every
  other app instance updates its local view (see `Gamend.Cache.Sync`).

  Version-keyed caches embed the counter in their data keys, so any change to
  the counter forces a fresh recompute on the next read. Remote nodes with a shared L2
  evict their L1 copy and reload the shared count. Single-level caches bump L1
  locally to keep the counter moving forward.
  """
  @spec bump_version(term()) :: :ok
  def bump_version(key) do
    bump(key)
    again_after_commit(fn -> bump(key) end)
  end

  defp bump(key) do
    # Nebulex returns {:ok, counter} | {:error, t}; no caller wants either.
    _ = incr(key, 1, default: 1)

    Phoenix.PubSub.broadcast(
      Gamend.PubSub,
      @invalidation_topic,
      {:cache_bump_version, key, Node.self()}
    )
  end

  @doc "PubSub topic that `invalidate/1` broadcasts on."
  @spec invalidation_topic() :: String.t()
  def invalidation_topic, do: @invalidation_topic
end
