defmodule Gamend.Groups.GroupRole do
  @moduledoc """
  The roles every server has: `group_members.role` is one of these, or one a
  host or plugin declares between them (`Gamend.Groups.Roles`).
  """

  use Gamend.Names, ~w(admin member)
end
