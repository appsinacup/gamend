defmodule Gamend.CacheRedisSerializerTest do
  use ExUnit.Case, async: true

  alias Gamend.Cache.L2.RedisSerializer, as: Serializer
  alias Nebulex.Adapters.Redis

  test "Redis counter replies decode to integers" do
    assert Serializer.decode_value("0", []) === 0
    assert Serializer.decode_value("42", []) === 42
    assert Serializer.decode_value("-5", []) === -5
    assert Serializer.decode_value("-9223372036854775808", []) === -9_223_372_036_854_775_808
    assert Serializer.decode_value("9223372036854775807", []) === 9_223_372_036_854_775_807
  end

  test "values that look like counters still round-trip as binaries" do
    for value <- ["0", "42", "-5"] do
      encoded = Serializer.encode_value(value, [])
      assert Serializer.decode_value(encoded, []) === value
      assert Redis.decode_value(encoded, []) === value
    end
  end

  test "integers use the native counter format and old encoded integers still decode" do
    for value <- [0, -42, 42, -9_223_372_036_854_775_808, 9_223_372_036_854_775_807] do
      assert Serializer.encode_value(value, []) === Integer.to_string(value)
      assert Serializer.decode_value(Redis.encode_value(value, []), []) === value
    end
  end

  test "other values keep the default Redis format" do
    for value <- [
          "",
          "0042",
          "+42",
          "42.0",
          "9223372036854775808",
          9_223_372_036_854_775_808,
          nil,
          %{value: "42"}
        ] do
      encoded = Redis.encode_value(value, [])
      assert Serializer.encode_value(value, []) === encoded
      assert Serializer.decode_value(encoded, []) === value
    end
  end
end
