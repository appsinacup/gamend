defmodule GamendWeb.AdminLive.ReportAction do
  @moduledoc """
  What an admin can do with a report, from either queue
  (`GamendWeb.AdminLive.ReportForm`). `dismiss` and `delete_message` are the
  chat queue's.
  """

  use Gamend.Names, ~w(dismiss delete_message warn mute ban)

  @doc "The ones that act on the reported player, in button order."
  @spec on_player() :: [t()]
  def on_player, do: @all -- ~w(dismiss delete_message)
end
