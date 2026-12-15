defmodule GamendWeb.LeaderboardChannel do
  @moduledoc """
  Channel for watching one leaderboard.

  Topic: "leaderboard:<leaderboard_id>" (an id, not a slug: a slug names
  another board each season)

  The events say what to read again and carry no scores: a busy board takes
  one from every player at once, and which of its pages a client shows is the
  client's to ask for.

  ## Events pushed to clients

  - `"records_changed"` - Scores were written, at most once a second
  - `"updated"` - The board was edited, or ended
  - `"deleted"` - The board was deleted; the channel closes

  Each carries `%{leaderboard_id, slug}`.
  """

  use GamendWeb, :channel

  import GamendWeb.ChannelPush

  alias Gamend.Leaderboards
  alias Gamend.Leaderboards.Leaderboard
  alias GamendWeb.ChannelEvents
  alias GamendWeb.Plugs.FeatureGate

  require Gamend.Realtime.RealtimeEvent, as: RealtimeEvent
  require GamendWeb.ChannelError, as: ChannelError

  # A banned account joins no channel but its own user channel.
  @impl true
  def join(topic, payload, socket) do
    with :ok <- GamendWeb.UserSocket.refuse_banned(socket),
         do: join_topic(topic, payload, socket)
  end

  # Same flag and same answer as GET /api/v1/leaderboards/:id.
  defp join_topic("leaderboard:" <> id, _payload, socket) do
    with true <- FeatureGate.enabled?(:list_leaderboards) || ChannelError.listing_disabled(),
         {:ok, id} <- Ecto.UUID.cast(id),
         %Leaderboard{} = leaderboard <- Leaderboards.get_leaderboard(id) do
      GamendWeb.ConnectionTracker.register(:leaderboard_channel, %{
        leaderboard_id: id,
        user_id: socket.assigns.current_scope.user_id
      })

      {:ok,
       socket
       |> assign(:leaderboard_id, id)
       |> assign(:ref, %{leaderboard_id: id, slug: leaderboard.slug})}
    else
      ChannelError.listing_disabled() = reason -> {:error, %{reason: reason}}
      _missing -> {:error, %{reason: ChannelError.not_found()}}
    end
  end

  @impl true
  # Answer and stay up — see LobbyChannel.
  def handle_in(event, _payload, socket),
    do: ChannelEvents.unknown(event, socket, leaderboard: :leaderboard_id)

  @impl true
  def handle_info({:leaderboard_records_changed, _id}, socket) do
    push_event(socket, RealtimeEvent.records_changed(), socket.assigns.ref)
    {:noreply, socket}
  end

  def handle_info({:leaderboard_updated, _leaderboard}, socket) do
    push_event(socket, RealtimeEvent.updated(), socket.assigns.ref)
    {:noreply, socket}
  end

  def handle_info({:leaderboard_deleted, _leaderboard}, socket) do
    push_event(socket, RealtimeEvent.deleted(), socket.assigns.ref)
    {:stop, :normal, socket}
  end

  def handle_info(msg, socket), do: {:noreply, ChannelEvents.other_info(msg, socket)}
end
