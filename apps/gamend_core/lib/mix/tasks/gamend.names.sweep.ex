defmodule Mix.Tasks.Gamend.Names.Sweep do
  @shortdoc "Lists (or with --apply replaces) names the chat blocklist refuses"
  @moduledoc """
  `Gamend.Accounts.NameSweep.run/1` under Mix: every username, display
  name, group and lobby title the blocklist refuses. Nothing changes without
  `--apply`, which gives a refused username a generated one and clears a
  refused display name; groups and lobbies are only listed.

      mix gamend.names.sweep
      mix gamend.names.sweep --apply

  In a release, `bin/<app> rpc "Gamend.Accounts.NameSweep.run()"`.
  """
  use Mix.Task

  alias Gamend.Accounts.NameSweep

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [apply: :boolean])
    Mix.Task.run("app.start")

    found = NameSweep.run(apply: Keyword.get(opts, :apply, false))

    for key <- [:usernames, :display_names, :groups, :lobbies], {id, name} <- found[key] do
      Mix.shell().info("#{key} #{id} #{inspect(name)}")
    end

    Mix.shell().info(
      "#{length(found.usernames)} usernames, #{length(found.display_names)} display names, " <>
        "#{length(found.groups)} groups, #{length(found.lobbies)} lobbies; #{found.changed} changed"
    )
  end
end
