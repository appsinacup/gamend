defmodule GamendWeb.Plugs.RateLimitBucket do
  @moduledoc """
  The rate limit buckets the admin page shows by name. `auto_ban` counts an
  address's 429s toward a ban (`GamendWeb.Plugs.RateLimiter`).
  """

  use Gamend.Names, ~w(auth general client_logs auto_ban)
end
