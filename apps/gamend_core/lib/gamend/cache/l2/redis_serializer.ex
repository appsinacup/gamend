defmodule Gamend.Cache.L2.RedisSerializer do
  @moduledoc false

  use Nebulex.Adapters.Redis.Serializer

  @redis_integers -9_223_372_036_854_775_808..9_223_372_036_854_775_807
  defguard is_redis_integer(value) when value in @redis_integers

  # INCRBY writes a signed 64-bit decimal directly, bypassing serialization.
  # Decode it before an inclusive cache read copies the value into ETS.
  @impl true
  def decode_value(value, opts) do
    case redis_integer(value) do
      {:ok, integer} -> integer
      :error -> super(value, opts)
    end
  end

  # The default serializer writes binaries verbatim. Escape decimal strings
  # that would otherwise be indistinguishable from counters on read.
  @impl true
  def encode_value(value, _opts) when is_redis_integer(value), do: Integer.to_string(value)

  def encode_value(value, opts) do
    case redis_integer(value) do
      {:ok, _integer} ->
        :erlang.term_to_binary(value, Keyword.take(opts, [:compressed, :minor_version]))

      :error ->
        super(value, opts)
    end
  end

  defp redis_integer(value) when is_binary(value) and byte_size(value) <= 20 do
    case Integer.parse(value) do
      {integer, ""} when is_redis_integer(integer) ->
        if Integer.to_string(integer) == value, do: {:ok, integer}, else: :error

      _ ->
        :error
    end
  end

  defp redis_integer(_value), do: :error
end
