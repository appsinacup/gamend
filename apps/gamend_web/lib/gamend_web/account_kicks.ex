defmodule GamendWeb.AccountKicks do
  @moduledoc """
  Closes the open connections of an account that was banned or deleted, so
  either takes hold at once rather than at the next request.

  It listens on `Gamend.Bans.Cache.topic/0` and
  `Gamend.Accounts.Broadcasts.deletions_topic/0`. It waits `@grace_ms`, so what
  the account is owed is on its way first (the user channel's `account_banned`
  push, the redirect of the page that asked for the delete), then disconnects
  the account's sockets (`user_socket:<id>`, `GamendWeb.UserSocket`) and its
  open pages (each browser session's LiveView topic,
  `GamendWeb.UserAuth.disconnect_sessions/1`).

  A banned account's reconnect into its limits: the socket to its user channel
  only, a page to `/suspended`. A deleted one's are nobody's any more: the
  socket is refused, and a page comes back signed out. Left open, a page went
  on as an account that was gone, each of its writes refused by the database.

  Only the node that placed the ban or deleted the account acts: the
  endpoint's broadcast reaches the connections on every node.
  """

  use GenServer

  require Logger

  alias Gamend.Accounts.Broadcasts
  alias Gamend.Accounts.Sessions
  alias Gamend.Bans.Cache

  @disconnect "disconnect"

  @grace_ms 500

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    # Off in tests: the kick reads session tokens, and this process has no
    # sandbox connection. Tests send it messages directly.
    if enabled?() do
      Phoenix.PubSub.subscribe(Gamend.PubSub, Cache.topic())
      Phoenix.PubSub.subscribe(Gamend.PubSub, Broadcasts.deletions_topic())
    end

    {:ok, %{}}
  end

  @impl true
  def handle_info({:bans, :put, {{:account, user_id}, _expires_at}, from_node}, state) do
    if from_node == Node.self(), do: Process.send_after(self(), {:kick, user_id}, @grace_ms)
    {:noreply, state}
  end

  # The sessions come along: the row they were read from is gone.
  def handle_info({:account_deleted, user_id, sessions}, state) do
    Process.send_after(self(), {:close, user_id, sessions}, @grace_ms)
    {:noreply, state}
  end

  def handle_info({:kick, user_id}, state) do
    kick(user_id)
    {:noreply, state}
  end

  def handle_info({:close, user_id, sessions}, state) do
    close(user_id, sessions)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc "Disconnects `user_id`'s sockets and open pages."
  @spec kick(String.t()) :: :ok
  def kick(user_id) do
    close(user_id, Sessions.session_tokens(user_id))
  rescue
    e ->
      Logger.error("could not disconnect banned account #{user_id}: " <> Exception.message(e))
      :ok
  end

  defp close(user_id, sessions) do
    GamendWeb.endpoint().broadcast("user_socket:#{user_id}", @disconnect, %{})
    GamendWeb.UserAuth.disconnect_sessions(sessions)
    :ok
  end

  defp enabled? do
    :gamend_web
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:enabled, true)
  end
end
