defmodule Gamend.Async do
  @moduledoc """
  Utilities for running best-effort background work.

  This is intentionally used for *non-critical* side effects (cache invalidation,
  notifications, hooks) where we want the caller to return quickly.

  Tasks are started under a `Task.Supervisor` bounded by `:max_children`
  (see the host application supervision tree). When the supervisor is at
  capacity, the work runs **inline in the caller** instead of spawning an
  unsupervised process — under overload the system degrades to synchronous
  execution, which applies natural back-pressure instead of growing an
  unbounded process count. If the supervisor isn't running at all (e.g.
  certain test setups), we fall back to `Task.start/1`. A caller holding a
  `Gamend.Lock.Local` key is not made to run it either: a hook in it that asks
  for the same key would wait for its own caller.

  Telemetry: `[:gamend, :async, :overload]` is emitted each time a task
  is executed inline because the supervisor was full.
  """

  alias Gamend.Lock.Local

  require Logger

  @supervisor Gamend.TaskSupervisor

  @type zero_arity_fun :: (-> any())

  @spec run(zero_arity_fun()) :: :ok
  def run(fun) when is_function(fun, 0) do
    wrapped = wrap(fun)

    # Inside a transaction the task would start while it holds the database,
    # see the write before it is committed (or one a rollback then erases), and
    # on SQLite wait for the very connection its spawner holds. It starts once
    # the transaction commits instead (`Gamend.AfterCommit`).
    Gamend.AfterCommit.defer(fn ->
      if inline?() do
        wrapped.()
        :ok
      else
        spawn_task(wrapped)
      end
    end)
  end

  # Tests set `:async_inline` so side effects land before assertions run, and so
  # a fire-and-forget task can't outlive the DB sandbox owner (which surfaced as
  # a storm of "owner exited" DBConnection errors).
  defp inline?, do: Application.get_env(:gamend_core, :async_inline, false)

  defp spawn_task(wrapped) do
    case Process.whereis(@supervisor) do
      nil ->
        _ = Task.start(wrapped)
        :ok

      _pid ->
        case Task.Supervisor.start_child(@supervisor, wrapped) do
          {:ok, _pid} ->
            :ok

          {:error, :max_children} ->
            :telemetry.execute([:gamend, :async, :overload], %{count: 1}, %{})
            run_over_capacity(wrapped)

          {:error, reason} ->
            Logger.error("async task could not be started: #{inspect(reason)}")
            :ok
        end
    end
  end

  # Inline (back-pressure), unless the caller holds a `Gamend.Lock.Local` key:
  # the work often runs a hook, in a process of its own, and one that asks for
  # that key would wait for this caller while this caller waits for it.
  defp run_over_capacity(wrapped) do
    if Local.holding?() do
      Logger.warning("async supervisor at capacity — task started unsupervised, a lock is held")
      _ = Task.start(wrapped)
    else
      Logger.warning("async supervisor at capacity — running task inline")
      wrapped.()
    end

    :ok
  end

  defp wrap(fun) do
    fn ->
      try do
        fun.()
      rescue
        e ->
          Logger.error("async task crashed: " <> Exception.format(:error, e, __STACKTRACE__))
      catch
        kind, reason ->
          Logger.error("async task crashed: #{inspect({kind, reason})}")
      end
    end
  end
end
