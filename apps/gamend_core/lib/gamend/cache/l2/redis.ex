defmodule Gamend.Cache.L2.Redis do
  @moduledoc """
  L2 cache backed by Redis.

  This cache is shared across app instances, enabling horizontal scaling.
  """

  use Nebulex.Cache,
    otp_app: :gamend_core,
    adapter: Gamend.Cache.L2.RedisAdapter

  alias Gamend.Cache.L2.RedisSerializer

  @impl true
  def init(opts), do: {:ok, Keyword.put_new(opts, :serializer, RedisSerializer)}
end
