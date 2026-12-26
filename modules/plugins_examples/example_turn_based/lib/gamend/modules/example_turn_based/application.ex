defmodule Gamend.Modules.ExampleTurnBased.Application do
  @moduledoc """
  The plugin's supervision tree: one supervisor the match processes run under.

  A plugin is an OTP application, so `mod:` in mix.exs is all it takes.
  """

  use Application

  alias Gamend.Modules.ExampleTurnBased.Match

  @impl true
  def start(_type, _args) do
    children = [{DynamicSupervisor, name: Match.supervisor(), strategy: :one_for_one}]
    Supervisor.start_link(children, strategy: :one_for_one, name: __MODULE__)
  end
end
