defmodule GamendWeb.TournamentChannel do
  @moduledoc """
  Channel for watching one tournament, entered or not.

  Topic: "tournament:<tournament_id>" (an id, not a slug)

  What an entrant is told about their own tournaments arrives on their user
  channel as `tournament_*` events, without joining this.

  ## Events pushed to clients

  - `"updated"` - Its state, its settings or its number of entries moved, at
    most once a second. Payload: `%{tournament_id, slug, state, entry_count}`
  - `"match_resolved"` - A match got its result. Payload: `%{tournament_id,
    slug, match_id, round, deadline_at, winner_entry_id}`
  - `"deleted"` - The tournament was deleted; the channel closes. Payload:
    `%{tournament_id, slug, state}`
  """

  use GamendWeb, :channel

  import GamendWeb.ChannelPush

  alias Gamend.Tournaments
  alias Gamend.Tournaments.Tournament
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

  # What GET /api/v1/tournaments/:id answers anyone, behind the pages' flag.
  defp join_topic("tournament:" <> id, _payload, socket) do
    with true <- FeatureGate.enabled?(:list_tournaments) || ChannelError.listing_disabled(),
         {:ok, id} <- Ecto.UUID.cast(id),
         %Tournament{} <- Tournaments.get_tournament(id) do
      GamendWeb.ConnectionTracker.register(:tournament_channel, %{
        tournament_id: id,
        user_id: socket.assigns.current_scope.user_id
      })

      {:ok, assign(socket, :tournament_id, id)}
    else
      ChannelError.listing_disabled() = reason -> {:error, %{reason: reason}}
      _missing -> {:error, %{reason: ChannelError.not_found()}}
    end
  end

  @impl true
  # Answer and stay up — see LobbyChannel.
  def handle_in(event, _payload, socket),
    do: ChannelEvents.unknown(event, socket, tournament: :tournament_id)

  @impl true
  def handle_info({:tournament_changed, payload}, socket) do
    # Sent even when it reads as the last one did: a new title or start time is
    # not in it, and the client reads the tournament again on it.
    push_event(socket, RealtimeEvent.updated(), payload)
    {:noreply, socket}
  end

  def handle_info({:tournament_match_resolved, payload}, socket) do
    push_event(socket, RealtimeEvent.match_resolved(), payload)
    {:noreply, socket}
  end

  def handle_info({:tournament_deleted, payload}, socket) do
    push_event(socket, RealtimeEvent.deleted(), payload)
    {:stop, :normal, socket}
  end

  def handle_info(msg, socket), do: {:noreply, ChannelEvents.other_info(msg, socket)}
end
