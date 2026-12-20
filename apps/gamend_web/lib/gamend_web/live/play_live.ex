defmodule GamendWeb.PlayLive do
  @moduledoc """
  LiveView wrapper that embeds the Godot web export (`/game/index.html`)
  inside the app layout so the navbar is visible.

  The game itself runs in an iframe with its own COOP/COEP headers
  (set by `GamendWeb.Plugs.GameHeaders`) so `SharedArrayBuffer` works.

  When the user is session-authenticated, this LiveView mints a short-lived
  JWT access-token (and a refresh-token) so the Godot game can call the API.
  They are handed over through **localStorage only**: the `GameAuth` hook writes
  `gamend_access_token` / `gamend_refresh_token`, and the game reads them with
  `JavaScriptBridge.eval("localStorage.getItem('gamend_refresh_token')")`.
  Logging out of the website removes them (`game_auth.js`) and ends them on the
  server (`GamendWeb.Auth.Tokens.for_website/2`).

  The iframe `src` is a CONSTANT and must stay one. `mount/2` runs at least
  twice per page (dead render, then connected mount, then again on every socket
  reconnect) and mints fresh tokens each time. When those tokens were part of
  the `src` fragment, every mount produced a different URL, the browser reloaded
  the iframe, and a second Godot/WASM instance booted before the first was
  collected — roughly doubling the heap and getting the tab killed on iOS.
  `phx-update="ignore"` does not save us here; the only safe answer is a `src`
  that cannot change.
  """
  use GamendWeb, :live_view

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias GamendWeb.Auth.Tokens
  alias GamendWeb.UserAuth

  @impl true
  def mount(_params, session, socket) do
    user = Scope.user(socket.assigns.current_scope)
    {:ok, assign(socket, token_data: build_token_data(user, socket, session))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_path={assigns[:current_path]}
      flush
    >
      <div
        id="game-container"
        phx-hook="GameViewport"
        class="relative w-full h-full overflow-hidden"
        style="touch-action: manipulation;"
      >
        <div
          id="game-auth"
          phx-hook="GameAuth"
          phx-update="ignore"
          data-access-token={@token_data[:access_token] || ""}
          data-refresh-token={@token_data[:refresh_token] || ""}
        >
        </div>

        <%!-- src is a literal on purpose: any change reloads the iframe and
              boots a second WASM instance. See the moduledoc. --%>
        <iframe
          id="game-frame"
          title={gettext("Game")}
          src="/game/index.html"
          class="w-full h-full border-0"
          allow="autoplay; fullscreen"
          allowfullscreen
          phx-update="ignore"
        ></iframe>
      </div>
    </Layouts.app>
    """
  end

  # The tokens end with this browser's sign-in, so a session that has none
  # (logged out since the page was asked for) hands none over.
  defp build_token_data(nil, _socket, _session), do: %{}

  defp build_token_data(user, socket, session) do
    case Accounts.sign_in_id(user.id, UserAuth.session_token(socket, session)) do
      nil -> %{}
      sign_in_id -> Tokens.for_website(user, sign_in_id)
    end
  end
end
