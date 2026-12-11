defmodule Gamend.Bans.Sync do
  @moduledoc """
  Keeps the node-local ban table (`Gamend.Bans.Cache`) in step with the
  database and the other app instances (`Gamend.CacheSync`).

  Ended bans are kept as history and deleted by `Gamend.Retention`, so there is
  no sweep here: `Cache.active?/1` drops an expired entry as it reads it.
  """

  use Gamend.CacheSync, cache: Gamend.Bans.Cache, tag: :bans, what: "persisted bans"
end
