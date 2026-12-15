defmodule Gamend.Coalesce do
  @moduledoc """
  Runs a function once for a burst of calls with the same key, for a broadcast
  that says "this changed, read it again".

  A leaderboard takes a score from every player at once, and each of its
  watchers is sent every broadcast: announcing each write is players times
  watchers messages. `run/2` runs the first call's function `window_ms/0`
  later and drops the ones that arrive meanwhile, so each node sends at most
  one message a window for each key.

  Nothing is missed: the key is free again before its function runs, so a
  change made while it reads schedules another run. The function therefore
  reads what it announces when it runs, and captures nothing but an id.

      Gamend.Coalesce.run({:leaderboard, id}, fn ->
        Gamend.Broadcast.publish("leaderboard:" <> id, {:leaderboard_records_changed, id})
      end)

  A call inside a transaction counts from its commit (`Gamend.AfterCommit`).
  Where the process is not running (a suite that does not start it) the
  function runs at once.
  """

  use GenServer

  @window_ms 1_000

  @doc "How long calls with one key are gathered."
  @spec window_ms() :: pos_integer()
  def window_ms, do: @window_ms

  @doc "Runs `fun` (through `Gamend.Async`) within a window, once for all calls with this `key`."
  @spec run(term(), (-> any())) :: :ok
  def run(key, fun) when is_function(fun, 0) do
    Gamend.AfterCommit.defer(fn -> schedule(key, fun) end)
  end

  # The table belongs to the process and goes with it, so a process that is
  # not there (or just died) is a missing table.
  defp schedule(key, fun) do
    if :ets.insert_new(__MODULE__, {key}), do: GenServer.cast(__MODULE__, {:run, key, fun})
    :ok
  rescue
    ArgumentError -> Gamend.Async.run(fun)
  end

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    :ets.new(__MODULE__, [:named_table, :public, :set, write_concurrency: true])
    {:ok, Keyword.get(opts, :window_ms, @window_ms)}
  end

  @impl true
  def handle_cast({:run, key, fun}, window_ms) do
    Process.send_after(self(), {:flush, key, fun}, window_ms)
    {:noreply, window_ms}
  end

  @impl true
  def handle_info({:flush, key, fun}, window_ms) do
    :ets.delete(__MODULE__, key)
    Gamend.Async.run(fun)
    {:noreply, window_ms}
  end
end
