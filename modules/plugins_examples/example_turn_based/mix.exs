defmodule ExampleTurnBased.MixProject do
  use Mix.Project

  def project do
    [
      app: :example_turn_based,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # `mod:` gives the plugin a supervision tree of its own: the server starts it
  # with the plugin and stops it before a reload.
  def application do
    [
      mod: {Gamend.Modules.ExampleTurnBased.Application, []},
      extra_applications: [:logger],
      env: [hooks_module: Gamend.Modules.ExampleTurnBased, round_ms: 15_000]
    ]
  end

  # NOTE: This example lives inside the main server repo, so we depend on the
  # in-repo SDK via a path dependency.
  defp deps do
    [
      {:gamend_sdk, path: "../../../sdk", runtime: false, optional: true},
      {:gamend_plugin_tools, path: "../../../sdk_tools", runtime: false}
    ]
  end
end
