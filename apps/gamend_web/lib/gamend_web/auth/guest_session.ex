defmodule GamendWeb.Auth.GuestSession do
  @moduledoc """
  The sign-in of a guest account a page has just made
  (`GamendWeb.UserAuth.ensure_user/1`), on its way to the browser.

  A LiveView cannot write the session cookie. The sign-in goes to the page
  over the socket, sealed, and the page posts it back to be written
  (`anonymous_session.js`, `GamendWeb.AnonymousSessionController`). Until
  then the page's process alone holds the account, and a connection lost in
  between left it with nobody: the visitor's page came back signed out, what
  they had just done on an account no one could open.

  So the server keeps the sealed sign-in too, for as long as it is good for,
  under the browser it was made for, and whatever that browser asks for next
  finds it (`waiting/1`):

    * a page that reconnects is the guest's from its mount, and is sent the
      sign-in again (`UserAuth.on_mount/4`)
    * an ordinary request, a reload or another page, is answered with the
      cookie (`UserAuth.fetch_current_scope_for_user/2`)
    * a second tab's first save uses the account and makes no other
      (`UserAuth.ensure_user/1`)

  A page can be back before the process it had is done: still making the
  guest, or saving what the guest was made for. That process tells it once
  all is saved (`tell_page/2`, `follow/1`), and it starts again.

  A browser here is its session and its address together (`browser/2`): the
  cookie of a visitor, copied or planted elsewhere, opens nothing.

  In `Gamend.Cache`, so with the cache off, or on several nodes with no
  shared level, the sign-in has the page alone to travel by.
  """

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Phoenix.LiveView
  alias Phoenix.LiveView.Socket

  @salt "anonymous session"
  @max_age_seconds 300

  @typedoc "What a guest's sign-in waits under, or nil for a browser with no session."
  @type browser :: {module(), binary()} | nil

  @doc """
  The browser a page or a request comes from. `csrf_token` is its session's:
  every page with a socket has one, no two browsers share it, and signing in
  or out makes a new one. Hashed, so the cache holds no secret of a session.
  """
  @spec browser(term(), term()) :: browser()
  def browser(csrf_token, ip) when is_binary(csrf_token) and is_binary(ip),
    do: {__MODULE__, :crypto.hash(:sha256, [csrf_token, ip])}

  def browser(_csrf_token, _ip), do: nil

  @doc "Keeps the sign-in of the session `token` for `browser`, five minutes."
  @spec keep(browser(), binary()) :: :ok
  def keep(nil, _token), do: :ok

  def keep(browser, token) do
    _ = Gamend.Cache.put(browser, seal(token), ttl: :timer.seconds(@max_age_seconds))
    :ok
  end

  @doc "The guest whose sign-in waits for `browser`, with its session token, or nil."
  @spec waiting(browser()) :: {User.t(), binary()} | nil
  def waiting(nil), do: nil

  # Asked on every signed-out request, so a cache that does not answer is one
  # with nothing waiting: the page is served all the same.
  def waiting(browser) do
    case Gamend.Cache.fetch(browser) do
      {:ok, sealed} when is_binary(sealed) -> open(sealed)
      _miss_or_error -> nil
    end
  end

  @doc """
  The guest a sealed sign-in is for, with its session token. nil for one that
  is altered or older than five minutes, whose session has ended, or whose
  account is no guest's any more.
  """
  @spec open(String.t()) :: {User.t(), binary()} | nil
  def open(sealed) when is_binary(sealed) do
    with {:ok, token} when is_binary(token) <-
           Phoenix.Token.decrypt(GamendWeb.endpoint(), @salt, sealed, max_age: @max_age_seconds),
         {%User{} = user, _inserted_at} <- Accounts.get_user_by_session_token(token),
         true <- User.anonymous?(user) do
      {user, token}
    else
      _refused -> nil
    end
  end

  @doc "Sends the page the sign-in of the session `token`, to post back."
  @spec send_to_page(Socket.t(), binary()) :: Socket.t()
  def send_to_page(%Socket{} = socket, token), do: push_sealed(socket, seal(token))

  @doc """
  Tells the page of `socket`, once the event at hand is done and so what it
  saved is saved, that `token`'s guest is there. Heard only if the page lost
  its connection meanwhile and is back on another process (`follow/1`).
  """
  @spec tell_page(Socket.t(), binary()) :: Socket.t()
  def tell_page(%Socket{} = socket, token) do
    LiveView.attach_hook(socket, __MODULE__, :after_render, fn socket ->
      message = {__MODULE__, seal(token)}
      _ = Phoenix.PubSub.broadcast_from(Gamend.PubSub, self(), topic(socket), message)
      LiveView.detach_hook(socket, __MODULE__, :after_render)
    end)
  end

  @doc """
  At the mount of a page that lost its connection and is back: listens for a
  guest the process it had is still at work on (`tell_page/2`). Told, the
  page is sent the sign-in, posts it and starts again, on what was saved.
  """
  @spec follow(Socket.t()) :: Socket.t()
  def follow(%Socket{} = socket) do
    with true <- LiveView.connected?(socket),
         %{"_mounts" => mounts} when is_integer(mounts) and mounts > 0 <-
           LiveView.get_connect_params(socket) do
      _ = Phoenix.PubSub.subscribe(Gamend.PubSub, topic(socket))
      LiveView.attach_hook(socket, __MODULE__, :handle_info, &hear/2)
    else
      _first_mount -> socket
    end
  end

  defp hear({__MODULE__, sealed}, socket), do: {:halt, push_sealed(socket, sealed)}
  defp hear(_message, socket), do: {:cont, socket}

  # A page keeps its id through every reconnect, and has it to itself.
  defp topic(socket), do: "guest_session:#{socket.id}"

  defp push_sealed(socket, sealed),
    do: LiveView.push_event(socket, "gamend:anonymous_session", %{token: sealed})

  defp seal(token), do: Phoenix.Token.encrypt(GamendWeb.endpoint(), @salt, token)
end
