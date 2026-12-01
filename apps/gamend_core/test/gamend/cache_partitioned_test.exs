defmodule Gamend.CachePartitionedTest do
  use ExUnit.Case, async: true

  alias Gamend.Cache
  alias Gamend.Cache.L1
  alias Gamend.Cache.L2.Partitioned

  setup do
    start_supervised!(
      {Cache,
       name: __MODULE__,
       bypass_mode: false,
       inclusion_policy: :inclusive,
       levels: [
         {L1, name: __MODULE__.L1},
         {Partitioned, name: __MODULE__.L2, primary: []}
       ]}
    )

    _ = Cache.put_dynamic_cache(__MODULE__)
    :ok
  end

  test "an L1 miss uses the partitioned entry for conditional writes and counters" do
    assert :ok = Cache.put(:insert, "original", level: 2)
    assert {:ok, false} = Cache.put_new(:insert, "rejected")
    assert Cache.get!(:insert) == "original"

    assert :ok = Cache.put(:replace, "original", level: 2)
    assert {:ok, true} = Cache.replace(:replace, "replacement")
    assert Cache.get!(:replace) == "replacement"

    assert {:ok, 7} = Cache.incr(:counter, 7, level: 2)
    assert {:ok, 8} = Cache.incr(:counter)
    assert Cache.get!(:counter) == 8
    assert Cache.get!(:counter, nil, level: 2) == 8
  end

  test "sync events discard local counters and pick up the partitioned count" do
    generation = {Cache, :generation, :entity}
    assert {:ok, 7} = Cache.incr(generation, 7, level: 2)
    assert {:ok, 7} = Cache.incr(:version, 7, level: 2)
    assert Cache.generation(:entity) == 7
    assert Cache.get!(:version) == 7

    assert {:ok, 9} = Cache.incr(generation, 2, level: 2)
    assert {:ok, 9} = Cache.incr(:version, 2, level: 2)
    assert :ok = Cache.bump_generation_local(:entity)
    assert :ok = Cache.bump_version_local(:version)

    assert Cache.generation(:entity) == 9
    assert Cache.get!(:version) == 9
  end
end
