defmodule Gamend.Idempotency.Status do
  @moduledoc """
  Where a keyed call stands (`Gamend.Idempotency.Record`):

  - `started` – claimed, and its action is running or the server stopped
    while it ran
  - `finished` – answered, with the reply kept
  - `lost` – it ended with no reply to give back: a server error, a timeout,
    or a reply too large to keep
  """
  use Gamend.Names, ~w(started finished lost)
end
