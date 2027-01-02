defmodule Gamend.Friends.Standing do
  @moduledoc """
  What another player is to a reader (`Gamend.Friends.standing/2`):
  `blocked`, the reader blocked them; `friend`; `sent`, the reader's friend
  request waits; else `none`, which is also what a player who blocked the
  reader is: they are not told. `all/0` runs from the one that says least
  to the one that says most: where a pair holds a row each way, the later
  stands.
  """

  use Gamend.Names, ~w(none sent friend blocked)
end
