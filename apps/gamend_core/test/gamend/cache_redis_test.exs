defmodule Gamend.CacheRedisTest do
  use ExUnit.Case, async: true

  alias Gamend.Cache
  alias Gamend.Cache.L1
  alias Gamend.Cache.L2.Redis

  @redis_server System.find_executable("redis-server")
  @redis_cli System.find_executable("redis-cli")
  @moduletag skip:
               if(@redis_server && @redis_cli,
                 do: false,
                 else: "Redis executables are not on PATH"
               )

  setup do
    directory = Path.join(System.tmp_dir!(), "gamend-redis-#{System.unique_integer([:positive])}")
    File.mkdir!(directory)
    socket = Path.join(directory, "redis.sock")

    on_exit(fn ->
      _ = System.cmd(@redis_cli, ["-s", socket, "SHUTDOWN", "NOSAVE"], stderr_to_stdout: true)
      File.rm_rf!(directory)
    end)

    assert {_, 0} =
             System.cmd(
               @redis_server,
               [
                 "--port",
                 "0",
                 "--unixsocket",
                 socket,
                 "--unixsocketperm",
                 "700",
                 "--save",
                 "",
                 "--daemonize",
                 "yes",
                 "--pidfile",
                 Path.join(directory, "redis.pid"),
                 "--logfile",
                 Path.join(directory, "redis.log")
               ],
               stderr_to_stdout: true
             )

    assert Enum.any?(1..50, fn _ ->
             case System.cmd(@redis_cli, ["-s", socket, "PING"], stderr_to_stdout: true) do
               {"PONG\n", 0} ->
                 true

               _ ->
                 Process.sleep(20)
                 false
             end
           end),
           File.read!(Path.join(directory, "redis.log"))

    start_supervised!(
      {Cache,
       name: __MODULE__,
       bypass_mode: false,
       inclusion_policy: :inclusive,
       levels: [
         {L1, name: __MODULE__.L1},
         {Redis,
          name: __MODULE__.L2,
          pool_size: 2,
          conn_opts: [host: {:local, socket}, sync_connect: true]}
       ]}
    )

    _ = Cache.put_dynamic_cache(__MODULE__)
    _ = Redis.put_dynamic_cache(__MODULE__.L2)
    :ok
  end

  test "reloads counters and ordinary values from L2 with their original types" do
    assert :ok = Cache.put_all(%{integer: 5, text: "5", nested: %{count: 5}, missing: nil})
    assert :ok = Cache.delete(:integer, level: 1)
    assert :ok = Cache.delete(:text, level: 1)

    assert %{integer: 5, text: "5", nested: %{count: 5}, missing: nil} ==
             Map.new(Redis.get_all!())

    assert Cache.get!(:integer) === 5
    assert Cache.get!(:text) === "5"
    assert {:ok, 6} = Cache.incr(:integer)
    assert {:ok, 6} = Redis.take(:integer)
    assert {:ok, false} = Redis.has_key?(:integer)
  end

  test "increments an existing counter without reapplying a nonzero default" do
    assert {:ok, 0} = Redis.incr(:zero, 0)
    assert {:ok, 1} = Redis.incr(:zero, 1, default: 10)
    assert {:ok, -9} = Redis.incr(:negative, 1, default: -10)

    results =
      1..16
      |> Task.async_stream(fn _ ->
        Redis.incr!(__MODULE__.L2, :counter, 1, default: 10, ttl: 30_000)
      end)
      |> Enum.map(fn {:ok, count} -> count end)

    assert Enum.sort(results) == Enum.to_list(11..26)
  end

  test "increments an older encoded integer without losing 64-bit precision" do
    previous = 9_007_199_254_740_992
    conn = Redis.fetch_conn!(name: __MODULE__.L2)
    key = Redis.encode_key(__MODULE__.L2, :legacy)

    assert {:ok, "OK"} =
             Redix.command(conn, ["SET", key, :erlang.term_to_binary(previous), "PX", 30_000])

    assert {:ok, 9_007_199_254_740_993} = Redis.incr(:legacy)
    assert {:ok, 9_007_199_254_740_994} = Redis.incr(:legacy)
    assert {:ok, ttl} = Redis.ttl(:legacy)
    assert ttl in 1..30_000
  end

  test "a rejected conditional bulk write leaves existing entries and TTLs intact" do
    assert :ok = Redis.put(:existing, :original)
    assert {:ok, false} = Redis.put_new_all(%{existing: :replacement, new: "7"}, ttl: 30_000)
    assert {:ok, :original} = Redis.fetch(:existing)
    assert {:ok, :infinity} = Redis.ttl(:existing)
    assert {:ok, false} = Redis.has_key?(:new)

    assert {:ok, true} = Redis.put_new_all(%{new: "7", second: 7}, ttl: 30_000)
    assert %{new: "7", second: 7} == Map.new(Redis.get_all!(in: [:new, :second]))
    assert {:ok, ttl} = Redis.ttl(:new)
    assert ttl in 1..30_000
  end
end
