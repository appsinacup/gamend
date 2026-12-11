defmodule Gamend.CacheSync do
  @moduledoc """
  A node-local ETS mirror kept in step with the database and the other app
  instances: `use Gamend.CacheSync, cache: Cache, tag: :bans, what: "..."`.

  After init it loads the table (`load/0`, the cache's `load_persisted/0`
  unless overridden); afterwards it applies the changes other instances
  broadcast on `cache.topic/0` as `{tag, event, payload, from_node}`. Events
  from this node are skipped: the writer already applied them.

  The first load runs in `handle_continue` and retries rather than failing
  the boot: `init/1` must not couple startup to the database being reachable
  (a rolling restart on an unmigrated table). Every failed attempt logs an
  error, so a missing table stays visible. `config :gamend_core, Module,
  enabled: false` keeps it idle (tests drive the cache directly: there is no
  sandbox connection for this process).
  """

  defmacro __using__(opts) do
    cache = Keyword.fetch!(opts, :cache)
    tag = Keyword.fetch!(opts, :tag)
    what = Keyword.fetch!(opts, :what)

    quote do
      use GenServer

      require Logger

      @retry_ms :timer.seconds(10)

      def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl true
      def init(_opts) do
        Phoenix.PubSub.subscribe(Gamend.PubSub, unquote(cache).topic())

        if Gamend.CacheSync.enabled?(__MODULE__),
          do: {:ok, %{loaded?: false}, {:continue, :load_persisted}},
          else: {:ok, %{loaded?: true}}
      end

      @impl true
      def handle_continue(:load_persisted, state), do: {:noreply, attempt_load(state)}

      @impl true
      def handle_info({unquote(tag), event, payload, from_node}, state) do
        if from_node != Node.self(), do: unquote(cache).apply_remote(event, payload)
        {:noreply, state}
      end

      def handle_info(:retry_load, state), do: {:noreply, attempt_load(state)}
      def handle_info(_message, state), do: {:noreply, state}

      @doc false
      def load, do: unquote(cache).load_persisted()

      defoverridable load: 0

      defp attempt_load(%{loaded?: true} = state), do: state

      defp attempt_load(state) do
        load()
        %{state | loaded?: true}
      rescue
        e ->
          Logger.error(
            "could not load #{unquote(what)} (retrying in #{div(@retry_ms, 1000)}s): " <>
              Exception.message(e)
          )

          Process.send_after(self(), :retry_load, @retry_ms)
          state
      end
    end
  end

  @doc false
  def enabled?(module) do
    :gamend_core |> Application.get_env(module, []) |> Keyword.get(:enabled, true)
  end
end
