defmodule Gamend.Cache.Sync do
  @moduledoc """
  Applies cache invalidations broadcast by other app instances.

  `Gamend.Cache.invalidate/1` deletes a key locally and broadcasts it on
  `Gamend.Cache.invalidation_topic/0`; each other node evicts the key from
  its L1 so all instances converge immediately instead of waiting for the
  entry's TTL. Events originating on this node are skipped — the caller
  already deleted the key locally.

  The eviction is made by PubSub as it delivers the broadcast
  (`Phoenix.PubSub.Sender`), not by this process from its mailbox: PubSub
  hands on one sender's broadcasts in order, so a write that evicts and then
  announces itself is evicted here before any page here hears of it. Left to
  a mailbox, the page could read first and draw the old value, with nothing
  after to tell it to read again. This process only holds the subscription.
  """

  use GenServer

  @behaviour Phoenix.PubSub.Sender

  require Logger

  alias Gamend.Cache
  alias Gamend.Cache.L1

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    topic = Cache.invalidation_topic()
    :ok = Phoenix.PubSub.subscribe(Gamend.PubSub, topic, sender: {__MODULE__, topic})
    {:ok, %{}}
  end

  @impl Phoenix.PubSub.Sender
  def send(_pid, _meta, {_event, _key, from_node} = message, state) do
    if from_node != Node.self(), do: apply_remote(message)
    state
  end

  # Runs in PubSub's own process, which carries every broadcast of the node:
  # a cache that is down (restarting) costs this eviction, never that process.
  defp apply_remote(message) do
    evict(message)
  rescue
    error ->
      Logger.error("cache sync: #{inspect(message)} not applied: #{Exception.message(error)}")
  end

  # As `Gamend.Cache.invalidate/1` does locally, so a fill in flight here
  # drops what it read before the write.
  defp evict({:cache_invalidate, key, _from_node}) do
    _ = Cache.bump_generation_local(key)
    _ = L1.delete(key)
    :ok
  end

  defp evict({:cache_bump_version, key, _from_node}), do: Cache.bump_version_local(key)
end
