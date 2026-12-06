defmodule Gamend.Payments.ProviderId do
  @moduledoc """
  The payment providers core knows, as stored in `purchases.provider`.
  """

  use Gamend.Names, ~w(stripe apple google steam)

  @stores ~w(apple google steam)

  @doc """
  The app stores: each sets its own prices, so a row of theirs names no price
  a client could pick for itself.
  """
  @spec stores() :: [String.t()]
  def stores, do: @stores
end
