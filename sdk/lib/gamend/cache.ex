defmodule Gamend.Cache do
  @moduledoc ~S"""
  Server cache backed by Nebulex, with local storage and an optional shared L2.

  Plugins can use this to cache expensive computations (e.g. API calls,
  PDF generation, data transformations) so that repeated hook calls return
  instantly from cache.

  ## Quick start — `cached/3`

  The simplest way to cache a hook function. Checks the cache first; on miss,
  runs the function, stores the result, and returns it:

      defmodule Gamend.Modules.MyPlugin do
        use Gamend.Hooks

        def generate_cheatsheet(lang) do
          Gamend.Cache.cached({:my_plugin, :cheatsheet, lang}, ttl: :timer.minutes(30), fn ->
            do_expensive_pdf_generation(lang)
          end)
        end
      end

  ## Manual get/put

  For more control (conditional caching, partial updates, etc.):

      def my_hook(lang) do
        cache_key = {:my_plugin, :data, lang}

        case Gamend.Cache.get(cache_key) do
          {:ok, nil} ->
            result = expensive_work(lang)
            with :ok <- Gamend.Cache.put(cache_key, result, ttl: :timer.minutes(10)) do
              {:ok, result}
            end

          reply ->
            reply
        end
      end

  ## Cache keys

  Use namespaced tuples to avoid collisions with other plugins and the server:

      {:my_plugin, :resource_type, resource_id}

  ## Options

  - **`:ttl`** — time-to-live in milliseconds. After this time the entry is
    eligible for eviction. Cache entries can also be evicted before their TTL.

  ## Version-based invalidation

  For data that changes (e.g. leaderboard entries, user profiles), embed a
  version counter in the cache key. When data changes, increment the version
  so the next read produces a cache miss:

      defp invalidate(entity_id) do
        Gamend.Cache.incr({:my_plugin, :version, entity_id}, 1, default: 1)
      end

      def get_data(entity_id) do
        with {:ok, version} <- Gamend.Cache.get({:my_plugin, :version, entity_id}) do
          {:ok,
           Gamend.Cache.cached(
             {:my_plugin, :data, version || 1, entity_id},
             ttl: :timer.minutes(5),
             fn -> fetch_from_db(entity_id) end
           )}
        end
      end

  At runtime, plugins call the server's Nebulex-backed implementation. See
  the Cache Setup guide for how Redis L2 behaves when a key is missing in L1.
  """

  @doc """
  Cache-through helper: returns the cached value for `key`, or computes and
  caches the result of `fun`.

  This is the recommended way to add caching to hook functions. It combines
  `get` + `put` in a single call:

      Gamend.Cache.cached({:my_plugin, :data, id}, ttl: :timer.minutes(10), fn ->
        expensive_computation(id)
      end)

  ## Options

  - `:ttl` — time-to-live in milliseconds
  """
  @spec cached(term(), keyword(), (-> term())) :: term()
  def cached(_key, _opts \\ [], _fun) do
    stub!("cached/3")
  end

  @doc "Get a cached value by key. Returns `{:ok, nil}` on cache miss."
  @spec get(term()) :: {:ok, term()} | {:error, term()}
  def get(_key) do
    stub!("get/1")
  end

  @doc """
  Store a value in the cache.

  ## Options

  - `:ttl` — time-to-live in milliseconds (e.g. `ttl: :timer.minutes(10)`)
  """
  @spec put(term(), term(), keyword()) :: :ok | {:error, term()}
  def put(_key, _value, _opts \\ []) do
    stub!("put/3")
  end

  @doc "Delete a cache entry by key."
  @spec delete(term()) :: :ok | {:error, term()}
  def delete(_key) do
    stub!("delete/1")
  end

  @doc "Check whether a key exists in the cache."
  @spec has_key?(term()) :: {:ok, boolean()} | {:error, term()}
  def has_key?(_key) do
    stub!("has_key?/1")
  end

  @doc """
  Increment an integer counter.

  Returns `{:ok, count}` on success. A cache entry created by the increment
  starts at `:default + amount`. With Redis L2, the result is the shared
  Redis count. With other backends, the result comes from the first level.

  ## Options

  - `:default` — initial value if key doesn't exist (default: `0`)
  """
  @spec incr(term(), integer(), keyword()) :: {:ok, integer()} | {:error, term()}
  def incr(_key, _amount \\ 1, _opts \\ []) do
    stub!("incr/3")
  end

  defp stub!(fun) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder -> nil
      _ -> raise "Gamend.Cache.#{fun} is a stub - only available at runtime on Gamend"
    end
  end
end
