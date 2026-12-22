defmodule Gamend.Reports.PlayerTopic do
  @moduledoc """
  What a report about a player is about (`Gamend.Reports.Kinds.Player`), in the
  order a form lists them.
  """

  use Gamend.Names, ~w(cheating exploiting griefing offensive_name other)
end
