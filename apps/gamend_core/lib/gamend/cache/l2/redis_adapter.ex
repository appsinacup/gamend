defmodule Gamend.Cache.L2.RedisAdapter do
  @moduledoc false

  @behaviour Nebulex.Adapter
  @behaviour Nebulex.Adapter.Info
  @behaviour Nebulex.Adapter.KV
  @behaviour Nebulex.Adapter.Queryable

  use Nebulex.Adapter.CompositeKV
  use Nebulex.Adapter.Observable

  import Gamend.Cache.L2.RedisSerializer, only: [is_redis_integer: 1]

  alias Gamend.Cache.L2.RedisSerializer
  alias Nebulex.Adapters.Redis
  alias Nebulex.Adapters.Redis.Client

  @impl true
  defmacro __before_compile__(_env) do
    quote do
      require Redis
      Redis.__before_compile__(__ENV__)
    end
  end

  @impl true
  defdelegate init(opts), to: Redis
  @impl true
  defdelegate fetch(meta, key, opts), to: Redis
  @impl true
  defdelegate put(meta, key, value, on_write, ttl, keep_ttl?, opts), to: Redis
  @impl true
  defdelegate delete(meta, key, opts), to: Redis
  @impl true
  defdelegate take(meta, key, opts), to: Redis
  @impl true
  defdelegate has_key?(meta, key, opts), to: Redis
  @impl true
  defdelegate ttl(meta, key, opts), to: Redis
  @impl true
  defdelegate expire(meta, key, ttl, opts), to: Redis
  @impl true
  defdelegate touch(meta, key, opts), to: Redis
  @impl true
  defdelegate execute(meta, query, opts), to: Redis
  @impl true
  defdelegate stream(meta, query, opts), to: Redis
  @impl true
  defdelegate info(meta, spec, opts), to: Redis

  # A failed conditional write must leave existing entries and their TTLs alone.
  @put_new_with_ttl """
  for _, key in ipairs(KEYS) do
    if redis.call('EXISTS', key) == 1 then return 0 end
  end
  for index, key in ipairs(KEYS) do
    redis.call('SET', key, ARGV[index + 1])
    redis.call('PEXPIRE', key, ARGV[1])
  end
  return 1
  """

  @impl true
  def put_all(%{mode: :standalone} = meta, entries, :put_new, ttl, opts) when is_integer(ttl) do
    {keys, values} =
      entries
      |> Enum.map(fn {key, value} ->
        {meta.serializer.encode_key(key, meta.encode_key_opts),
         meta.serializer.encode_value(value, meta.encode_value_opts)}
      end)
      |> Enum.unzip()

    command = Enum.concat([["EVAL", @put_new_with_ttl, length(keys)], keys, [ttl | values]])

    with {:ok, result} <- Client.command(meta, command, opts), do: {:ok, result == 1}
  end

  def put_all(meta, entries, on_write, ttl, opts),
    do: Redis.put_all(meta, entries, on_write, ttl, opts)

  # Apply the default only on a miss, in the same Redis operation as the bump.
  # Return a decimal string to preserve Redis's full 64-bit precision in Lua.
  # Convert an older ETF integer only if its bytes are still current.
  @increment """
  local key = KEYS[1]
  local current = redis.call('GET', key)
  if not current then
    redis.call('INCRBY', key, ARGV[2])
  elseif current == ARGV[4] and ARGV[4] ~= '' then
    redis.call('SET', key, ARGV[5], 'KEEPTTL')
  elseif string.byte(current, 1) == 131 then
    return {current}
  else
    redis.call('INCRBY', key, ARGV[1])
  end
  if ARGV[3] ~= '' then
    redis.call('PEXPIRE', key, ARGV[3])
  end
  return redis.call('GET', key)
  """

  @impl true
  def update_counter(%{serializer: RedisSerializer} = meta, key, amount, default, ttl, opts) do
    redis_key = RedisSerializer.encode_key(key, meta.encode_key_opts)
    ttl = if ttl == :infinity, do: "", else: ttl
    command = ["EVAL", @increment, 1, redis_key, amount, default + amount, ttl]
    increment(meta, command, amount, Keyword.put(opts, :key, redis_key), "", "")
  end

  def update_counter(meta, key, amount, default, ttl, opts),
    do: Redis.update_counter(meta, key, amount, default, ttl, opts)

  defp increment(meta, command, amount, opts, previous, replacement) do
    case Client.command(meta, command ++ [previous, replacement], opts) do
      {:ok, value} when is_binary(value) ->
        {:ok, String.to_integer(value)}

      {:ok, [legacy]} ->
        with integer when is_integer(integer) <-
               RedisSerializer.decode_value(legacy, meta.decode_value_opts),
             next when is_redis_integer(next) <- integer + amount do
          increment(meta, command, amount, opts, legacy, Integer.to_string(next))
        else
          _ -> {:error, %Redix.Error{message: "ERR value is not an integer or out of range"}}
        end

      {:error, _} = error ->
        error
    end
  end
end
