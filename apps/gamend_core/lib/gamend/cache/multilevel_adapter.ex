defmodule Gamend.Cache.MultilevelAdapter do
  @moduledoc false

  @behaviour Nebulex.Adapter
  @behaviour Nebulex.Adapter.Info
  @behaviour Nebulex.Adapter.KV
  @behaviour Nebulex.Adapter.Queryable
  @behaviour Nebulex.Adapter.Transaction

  use Nebulex.Adapter.CompositeKV
  use Nebulex.Adapter.Observable

  alias Gamend.Cache.L2.Partitioned
  alias Gamend.Cache.L2.Redis
  alias Nebulex.Adapters.Multilevel

  @impl true
  defmacro __before_compile__(_env) do
    quote do
      require Multilevel
      Multilevel.__before_compile__(__ENV__)
    end
  end

  @impl true
  defdelegate init(opts), to: Multilevel
  @impl true
  defdelegate put_all(meta, entries, on_write, ttl, opts), to: Multilevel
  @impl true
  defdelegate delete(meta, key, opts), to: Multilevel
  @impl true
  defdelegate take(meta, key, opts), to: Multilevel
  @impl true
  defdelegate has_key?(meta, key, opts), to: Multilevel
  @impl true
  defdelegate ttl(meta, key, opts), to: Multilevel
  @impl true
  defdelegate expire(meta, key, ttl, opts), to: Multilevel
  @impl true
  defdelegate touch(meta, key, opts), to: Multilevel
  @impl true
  defdelegate execute(meta, query, opts), to: Multilevel
  @impl true
  defdelegate stream(meta, query, opts), to: Multilevel
  @impl true
  defdelegate transaction(meta, fun, opts), to: Multilevel
  @impl true
  defdelegate in_transaction?(meta, opts), to: Multilevel
  @impl true
  defdelegate info(meta, spec, opts), to: Multilevel

  def shared_l2?(%{levels: [_, %{cache: cache}]}), do: cache in [Partitioned, Redis]
  def shared_l2?(_meta), do: false

  @impl true
  def fetch(meta, key, opts) do
    if shared_l2?(meta) and is_nil(opts[:level]) and opts[:reverse] in [false, nil] do
      case Multilevel.fetch(meta, key, Keyword.put(opts, :level, 1)) do
        {:error, %Nebulex.KeyError{}} ->
          with_local_key(meta, key, fn -> Multilevel.fetch(meta, key, opts) end)

        result ->
          result
      end
    else
      Multilevel.fetch(meta, key, opts)
    end
  end

  @impl true
  def put(meta, key, value, on_write, ttl, keep_ttl?, opts)
      when on_write in [:put_new, :replace] do
    shared_write(meta, key, opts, fn opts ->
      Multilevel.put(meta, key, value, on_write, ttl, keep_ttl?, opts)
    end)
  end

  def put(meta, key, value, on_write, ttl, keep_ttl?, opts),
    do: Multilevel.put(meta, key, value, on_write, ttl, keep_ttl?, opts)

  @impl true
  def update_counter(meta, key, amount, default, ttl, opts) do
    shared_write(meta, key, opts, fn opts ->
      Multilevel.update_counter(meta, key, amount, default, ttl, opts)
    end)
  end

  def evict_local(meta, key) do
    with_local_key(meta, key, fn -> Multilevel.delete(meta, key, level: 1) end)
  end

  # L2 decides whether the key exists and returns the shared counter value.
  # Evict L1 after the command, even when L2 rejects the write or times out.
  # A local refill must not restore a value read before this eviction.
  defp shared_write(meta, key, opts, fun) do
    if shared_l2?(meta) and is_nil(opts[:level]) do
      with_local_key(meta, key, fn ->
        result = fun.(Keyword.put(opts, :level, 2))
        _ = Multilevel.delete(meta, key, level: 1)
        result
      end)
    else
      fun.(opts)
    end
  end

  defp with_local_key(meta, key, fun) do
    :global.trans({{__MODULE__, meta.name, key}, self()}, fun, [node()])
  end
end
