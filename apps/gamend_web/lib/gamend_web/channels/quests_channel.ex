defmodule GamendWeb.QuestsChannel do
  @moduledoc """
  Channel for the quest catalogue.

  Topic: "quests"

  A player's own progress arrives on their user channel as `quest_*` events,
  without joining this, and no one else's is ever sent.

  ## Events pushed to clients

  - `"quests_changed"` - A quest was added, edited or removed: read the list
    again. Payload: empty
  """

  use GamendWeb, :channel

  import GamendWeb.ChannelPush

  alias GamendWeb.ChannelEvents
  alias GamendWeb.Plugs.FeatureGate

  require Gamend.Realtime.RealtimeEvent, as: RealtimeEvent
  require GamendWeb.ChannelError, as: ChannelError
  require GamendWeb.ChannelTopic, as: ChannelTopic

  # A game writing its catalogue at boot saves hundreds of quests in a row,
  # each a broadcast, and every client reads the whole list again for the one
  # event it gets.
  @gather_ms 1_000

  # A banned account joins no channel but its own user channel.
  @impl true
  def join(topic, payload, socket) do
    with :ok <- GamendWeb.UserSocket.refuse_banned(socket),
         do: join_topic(topic, payload, socket)
  end

  # Same flag as GET /api/v1/quests.
  defp join_topic(ChannelTopic.quests(), _payload, socket) do
    if FeatureGate.enabled?(:list_quests) do
      GamendWeb.ConnectionTracker.register(:quests_channel)
      {:ok, assign(socket, :gathering, false)}
    else
      {:error, %{reason: ChannelError.listing_disabled()}}
    end
  end

  @impl true
  # Answer and stay up — see LobbyChannel.
  def handle_in(event, _payload, socket), do: ChannelEvents.unknown(event, socket)

  @impl true
  def handle_info({:quests_changed}, %{assigns: %{gathering: true}} = socket),
    do: {:noreply, socket}

  def handle_info({:quests_changed}, socket) do
    Process.send_after(self(), :push_quests_changed, @gather_ms)
    {:noreply, assign(socket, :gathering, true)}
  end

  def handle_info(:push_quests_changed, socket) do
    push_event(socket, RealtimeEvent.quests_changed(), %{})
    {:noreply, assign(socket, :gathering, false)}
  end

  def handle_info(msg, socket), do: {:noreply, ChannelEvents.other_info(msg, socket)}
end
