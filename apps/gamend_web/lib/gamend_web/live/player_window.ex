defmodule GamendWeb.PlayerWindow do
  @moduledoc """
  Another player's window, where players meet (a leaderboard's row, a host's
  own list): who they are, Add friend, Report and Block. Report asks what is
  wrong (`Gamend.Reports.Kinds.Player`'s topics) and files it
  (`Gamend.Reports.create/2`, source `host`), then offers Block; Block says
  what it does before it is done (`Gamend.Friends.block_user/2`). A player
  the reader blocked has one card: Unblock.

  Render one on the page, outside any form, and open it for a player:

      <.live_component
        module={GamendWeb.PlayerWindow}
        id="player-window"
        current_scope={@current_scope}
      />

      GamendWeb.PlayerWindow.open("player-window", user_id)
      GamendWeb.PlayerWindow.open("player-window", user_id, :report)

  It opens for a signed-in reader and another player's account, and stays
  shut for anyone else. The page hears
  `{GamendWeb.PlayerWindow, id, {:befriended | :blocked | :unblocked, user_id}}`
  once the reader did one, `id` the window's own (a page may hold two), and
  draws what changed (`blocked_card/1` for a
  row of a player the reader blocked, `Gamend.Friends.blocked_ids/2`).
  """
  use GamendWeb, :live_component

  alias Gamend.Accounts
  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias Gamend.Friends
  alias Gamend.Reports
  alias Gamend.Reports.Kinds.Player
  alias GamendWeb.LiveHelpers
  alias GamendWeb.Reports.FormComponents
  alias GamendWeb.Reports.KindUI
  alias GamendWeb.Reports.PlayerKind

  require Gamend.Friends.Standing, as: Standing
  require Gamend.Reports.ReportSource, as: ReportSource

  @typedoc "Where the window opens: their card, the report, or the block."
  @type step :: :card | :report | :block

  @doc "Opens the window `id` for the player `user_id`, at `step`."
  @spec open(String.t(), String.t(), step()) :: :ok
  def open(id, user_id, step \\ :card) when step in [:card, :report, :block] do
    Phoenix.LiveView.send_update(__MODULE__, id: id, open: {user_id, step})
    :ok
  end

  attr :class, :any, default: nil, doc: "layout only (a width cap)"

  @doc """
  A player the reader blocked, as a list names them: no name and no picture,
  in a `player_card/1`'s place. The words are the page's own, so they take a
  second line where one is too short, where a name is cut.
  """
  def blocked_card(assigns) do
    ~H"""
    <div class={["flex min-w-0 items-center gap-2 text-muted", @class]}>
      <span class="grid size-8 shrink-0 place-items-center rounded-full bg-base-300">
        <.icon name="hero-no-symbol-solid" class="size-5" />
      </span>
      <span class="min-w-0 text-start leading-tight">{gettext("Blocked player")}</span>
    </div>
    """
  end

  @impl true
  def mount(socket), do: {:ok, shut(socket)}

  @impl true
  def update(%{open: {user_id, step}}, socket), do: {:ok, open_for(socket, user_id, step)}
  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  defp shut(socket),
    do:
      assign(socket,
        player: nil,
        step: :card,
        standing: Standing.none(),
        topic: nil,
        description: "",
        error: nil
      )

  defp open_for(socket, user_id, step) do
    with %User{id: me} <- Scope.user(socket.assigns[:current_scope]),
         id when is_binary(id) and id != me <- Gamend.UUIDv7.cast_or_nil(user_id),
         %User{} = player <- Accounts.get_user(id) do
      standing = Friends.standing(me, player.id)

      socket
      |> shut()
      |> assign(
        player: player,
        standing: standing,
        # A player the reader blocked has one card.
        step: if(standing == Standing.blocked(), do: :card, else: step)
      )
    else
      _ -> shut(socket)
    end
  end

  event("close")
  @impl true
  def handle_event("close", _params, socket), do: {:noreply, shut(socket)}

  event("step", to: :string)

  def handle_event("step", %{"to" => to}, socket) when to in ~w(report block) do
    {:noreply,
     acting(socket, fn _me, _player ->
       assign(socket, step: String.to_existing_atom(to), error: nil)
     end)}
  end

  def handle_event("step", _params, socket), do: {:noreply, socket}

  event("befriend")
  # A request of theirs to the reader is accepted by it.
  def handle_event("befriend", _params, socket) do
    {:noreply,
     acting(socket, fn me, player ->
       case Friends.create_request(me, player.id) do
         {:ok, _friendship} ->
           tell(socket, :befriended, player)
           assign(socket, standing: Friends.standing(me.id, player.id), error: nil)

         {:error, reason} ->
           assign(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))
       end
     end)}
  end

  event("report_change", topic: {:optional, :string}, description: {:optional, :string})

  def handle_event("report_change", params, socket),
    do: {:noreply, take_report(socket, params)}

  event("report_send", topic: {:optional, :string}, description: {:optional, :string})

  def handle_event("report_send", params, socket) do
    socket = take_report(socket, params)

    {:noreply,
     acting(socket, fn me, player ->
       report = %{
         "kind" => Player.key(),
         "topic" => socket.assigns.topic,
         "subject" => %{"id" => player.id},
         "description" => socket.assigns.description
       }

       context = %{
         user_id: me.id,
         locale: Gettext.get_locale(GamendWeb.Gettext),
         source: ReportSource.host()
       }

       case Reports.create(report, context) do
         {:ok, _report} -> assign(socket, step: :sent, error: nil)
         {:error, reason} -> assign(socket, :error, KindUI.refusal(PlayerKind, reason))
       end
     end)}
  end

  event("block")
  # The page draws what a block changes: the window only shuts.
  def handle_event("block", _params, socket) do
    {:noreply,
     acting(socket, fn me, player ->
       case Friends.block_user(me, player.id) do
         {:ok, _block} ->
           tell(socket, :blocked, player)
           shut(socket)

         {:error, reason} ->
           assign(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))
       end
     end)}
  end

  event("unblock")
  # A block lifted elsewhere meanwhile is lifted: the page reads it again.
  def handle_event("unblock", _params, socket) do
    {:noreply,
     acting(socket, fn me, player ->
       _ = Friends.unblock_user(me, player.id)
       tell(socket, :unblocked, player)
       shut(socket)
     end)}
  end

  # With the reader and the player the window is open for; unchanged while
  # it is shut (a click that raced its closing) or the reader signed out.
  defp acting(%{assigns: %{player: %User{} = player}} = socket, fun) do
    case Scope.user(socket.assigns[:current_scope]) do
      %User{} = me -> fun.(me, player)
      nil -> shut(socket)
    end
  end

  defp acting(socket, _fun), do: socket

  defp tell(socket, what, %User{id: id}),
    do: send(self(), {__MODULE__, socket.assigns.id, {what, id}})

  # What the form holds so far: a topic of the kind's, the words typed.
  defp take_report(socket, params) do
    assign(socket,
      topic: FormComponents.topic(Player, params, socket.assigns.topic),
      description: FormComponents.description(params, socket.assigns.description)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <div
        :if={@player}
        class="modal modal-open"
        role="dialog"
        aria-modal="true"
        aria-labelledby={"#{@id}-title"}
        phx-window-keydown="close"
        phx-key="Escape"
        phx-target={@myself}
      >
        <div class="modal-box max-w-sm space-y-3" data-step={@step}>
          <.pop_head
            title={title(@step, @standing, @player)}
            title_id={"#{@id}-title"}
            icon={step_icon(@step)}
            icon_class={if @step == :block, do: "text-error"}
            phx-click="close"
            phx-target={@myself}
          />
          <.card
            :if={@step == :card}
            standing={@standing}
            player={@player}
            myself={@myself}
          />
          <.report
            :if={@step == :report}
            id={@id}
            topic={@topic}
            description={@description}
            myself={@myself}
          />
          <.sent :if={@step == :sent} myself={@myself} />
          <.block :if={@step == :block} myself={@myself} />
          <p :if={@error} class="text-sm text-error" role="alert">{@error}</p>
        </div>
        <div class="modal-backdrop" phx-click="close" phx-target={@myself}></div>
      </div>
    </div>
    """
  end

  defp title(:card, Standing.blocked(), _player), do: gettext("Blocked player")
  defp title(:card, _standing, _player), do: gettext("Player")

  defp title(:block, _standing, player),
    do: gettext("Block %{name}?", name: LiveHelpers.public_user_name(player))

  defp title(_report, _standing, player),
    do: gettext("Report %{name}", name: LiveHelpers.public_user_name(player))

  defp step_icon(:card), do: "hero-user-solid"
  defp step_icon(:block), do: "hero-no-symbol-solid"
  defp step_icon(_report), do: "hero-flag-solid"

  attr :standing, :string, required: true
  attr :player, :any, required: true
  attr :myself, :any, required: true

  # Who they are and what the reader may do; a blocked player's, Unblock.
  defp card(%{standing: Standing.blocked()} = assigns) do
    ~H"""
    <p class="text-sm text-muted">{gettext("You blocked this player.")}</p>
    <button type="button" class="btn btn-surface btn-block" phx-click="unblock" phx-target={@myself}>
      {gettext("Unblock")}
    </button>
    """
  end

  defp card(assigns) do
    ~H"""
    <.player_card
      user={@player}
      name={LiveHelpers.public_user_name(@player)}
      class="max-w-full"
    />
    <button
      :if={@standing == Standing.none()}
      type="button"
      class="btn btn-surface btn-block"
      phx-click="befriend"
      phx-target={@myself}
    >
      <.icon name="hero-user-plus-solid" class="size-5" />
      {gettext("Add friend")}
    </button>
    <p :if={@standing == Standing.sent()} class="text-center text-sm text-muted">
      {gettext("Request sent")}
    </p>
    <div class="grid grid-cols-2 gap-2">
      <button
        type="button"
        class="btn btn-surface"
        phx-click="step"
        phx-value-to="report"
        phx-target={@myself}
      >
        <.icon name="hero-flag-solid" class="size-5" />
        {gettext("Report")}
      </button>
      <.block_step myself={@myself} />
    </div>
    """
  end

  attr :myself, :any, required: true

  # To the block's own step, which says what it does first.
  defp block_step(assigns) do
    ~H"""
    <button
      type="button"
      class="btn btn-outline btn-error"
      phx-click="step"
      phx-value-to="block"
      phx-target={@myself}
    >
      <.icon name="hero-no-symbol-solid" class="size-5" />
      {gettext("Block")}
    </button>
    """
  end

  attr :id, :string, required: true
  attr :topic, :string, default: nil
  attr :description, :string, required: true
  attr :myself, :any, required: true

  # What is wrong, as `/report` asks it: the kind's topics, and the words.
  defp report(assigns) do
    ~H"""
    <form
      id={"#{@id}-report"}
      phx-change="report_change"
      phx-submit="report_send"
      phx-target={@myself}
      class="space-y-3"
    >
      <FormComponents.topics kind={Player} ui={PlayerKind} topic={@topic} />
      <FormComponents.description
        kind={Player}
        topic={@topic}
        description={@description}
        rows={3}
        phx-debounce="300"
      />
      <button type="submit" class="btn btn-primary btn-block" disabled={is_nil(@topic)}>
        <.icon name="hero-paper-airplane-solid" class="size-5" />
        {gettext("Send report")}
      </button>
    </form>
    """
  end

  attr :myself, :any, required: true

  # Filed: Block is offered right after.
  defp sent(assigns) do
    ~H"""
    <div class="space-y-3 text-center">
      <.icon name="hero-check-circle-solid" class="mx-auto size-12 text-success" />
      <p class="text-lg font-semibold">{gettext("Thanks. We read every report.")}</p>
      <p class="text-sm text-muted">{gettext("You can also block this player.")}</p>
      <div class="grid grid-cols-2 gap-2">
        <.block_step myself={@myself} />
        <button type="button" class="btn btn-primary" phx-click="close" phx-target={@myself}>
          {gettext("Done")}
        </button>
      </div>
    </div>
    """
  end

  attr :myself, :any, required: true

  # What a block does, said before it is done.
  defp block(assigns) do
    ~H"""
    <ul class="space-y-2 text-sm">
      <li :for={{icon, line} <- block_lines()} class="flex gap-2">
        <.icon name={icon} class="size-5 shrink-0 text-muted" />
        <span>{line}</span>
      </li>
    </ul>
    <p class="text-sm text-muted">
      {gettext("They are not told. Undo it any time under Friends.")}
    </p>
    <div class="grid grid-cols-2 gap-2">
      <button type="button" class="btn btn-surface" phx-click="close" phx-target={@myself}>
        {gettext("Cancel")}
      </button>
      <button type="button" class="btn btn-error" phx-click="block" phx-target={@myself}>
        <.icon name="hero-no-symbol-solid" class="size-5" />
        {gettext("Block")}
      </button>
    </div>
    """
  end

  defp block_lines do
    [
      {"hero-user-group-solid", gettext("You will not be matched to play together.")},
      {"hero-user-plus-solid", gettext("They cannot ask to be your friend.")},
      {"hero-eye-slash-solid", gettext("Their name and picture are hidden from you.")}
    ]
  end
end
