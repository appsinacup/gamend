defmodule Gamend.Periodic do
  @moduledoc """
  A supervised job run on a timer: `use Gamend.Periodic, first: ms, what: "..."`
  and define `run/0` (the job) and `every_ms/0` (the wait after each run).

  The first run comes `first` ms after boot; each next one `every_ms/0` after
  the last ended. A run that raises is logged and the timer goes on.
  `config :gamend_core, Module, enabled: false` keeps it supervised but idle
  (test suites: the job has no sandbox connection to check out).
  """

  @doc "The job."
  @callback run() :: term()
  @doc "The wait after a run, in ms."
  @callback every_ms() :: pos_integer()

  defmacro __using__(opts) do
    first = Keyword.fetch!(opts, :first)
    what = Keyword.fetch!(opts, :what)

    quote do
      @behaviour Gamend.Periodic
      use GenServer

      require Logger

      def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

      @impl GenServer
      def init(_opts) do
        if Gamend.Periodic.enabled?(__MODULE__),
          do: Process.send_after(self(), :periodic_run, unquote(first))

        {:ok, nil}
      end

      @impl GenServer
      def handle_info(:periodic_run, state) do
        try do
          run()
        rescue
          e -> Logger.error("#{unquote(what)} failed: " <> Exception.message(e))
        end

        Process.send_after(self(), :periodic_run, every_ms())
        {:noreply, state}
      end

      def handle_info(_message, state), do: {:noreply, state}
    end
  end

  @doc false
  def enabled?(module),
    do: :gamend_core |> Application.get_env(module, []) |> Keyword.get(:enabled, true)
end
