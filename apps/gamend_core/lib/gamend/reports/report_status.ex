defmodule Gamend.Reports.ReportStatus do
  @moduledoc """
  A report's statuses. `open` is the only unresolved one. A report about
  content closes as `fixed`, `wontfix` or `duplicate`, one about a player as
  `actioned` or `dismissed` (`c:Gamend.Reports.Kind.closing/0`).
  """

  use Gamend.Names, ~w(open fixed wontfix duplicate actioned dismissed)

  @doc """
  Never stored: what a filing answers when the report's kind took it
  elsewhere (`c:Gamend.Reports.Kind.take/1`), so no row exists.
  """
  defmacro taken, do: "taken"
end
