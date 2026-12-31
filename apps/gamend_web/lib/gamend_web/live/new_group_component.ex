defmodule GamendWeb.NewGroupComponent do
  @moduledoc """
  A group made without leaving the page: a dialog asking its name (a random
  one to start), its slug (made from the name until it is typed into), its
  icon (one of the site's, `Gamend.Icons`, a random one picked, in a colour,
  or an image of one's own, `GamendWeb.GroupIconUpload`), and its type when the host
  allows more than one (`Gamend.Groups.types/0`, the first picked), and the
  group made from it (`Gamend.Groups.create_group/2`), its maker its admin. The page then hears
  `{GamendWeb.NewGroupComponent, {:created, group}}` and puts the group
  where it was wanted. Forge's project forms and Gamend Cloud's server forms
  offer the groups a person admins as the owner, and this beside them, so a
  first group is one name away.

  Render it outside the page's own form, which cannot hold another:

      <.live_component module={GamendWeb.NewGroupComponent} id="new-team" user={@user} />

  and open it from anywhere on the page with `open_button/1`, which may sit
  inside that form.
  """
  use GamendWeb, :live_component

  alias Gamend.Groups
  alias Gamend.Groups.Group
  alias GamendWeb.GroupIconUpload
  alias GamendWeb.GroupLabels
  alias GamendWeb.LiveHelpers

  # `icon_url_color`: the colour picked beside the icon (`<.icon_picker>`),
  # which the context puts on its URL (`Gamend.Icons.put_color/2`).
  @fields ["title", "slug", "type", "icon_url", "icon_url_color"]

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(open?: false, error: nil, types: Groups.types(), slug_auto: "")
     |> assign(:group_icon_upload?, nil)
     |> assign_form(Groups.change_group(%Group{}))}
  end

  # The image upload is set up once, for the reader the page gave
  # (`GroupIconUpload.allow/2`): `nil` until then.
  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    if is_nil(socket.assigns.group_icon_upload?),
      do: {:ok, GroupIconUpload.allow(socket, socket.assigns.user)},
      else: {:ok, socket}
  end

  event("open")
  # A random name, its slug and a random icon to start from
  # (`Gamend.Groups.change_new_group/0`).
  @impl true
  def handle_event("open", _params, socket) do
    changeset = Groups.change_new_group()

    {:noreply,
     socket
     |> assign(open?: true, error: nil, types: Groups.types())
     |> assign(:slug_auto, Ecto.Changeset.get_field(changeset, :slug))
     |> assign_form(changeset)}
  end

  event("close")

  def handle_event("close", _params, socket),
    do: {:noreply, socket |> GroupIconUpload.cancel_all() |> assign(:open?, false)}

  event("cancel_icon", ref: :string)

  def handle_event("cancel_icon", %{"ref" => ref}, socket),
    do: {:noreply, GroupIconUpload.cancel(socket, ref)}

  event("random_name")
  # A new random name, what else was typed so far staying.
  def handle_event("random_name", _params, socket) do
    params = Map.put(socket.assigns.form.params, "title", Groups.random_title())
    handle_event("validate", %{"group" => params}, socket)
  end

  event("validate", group: {:schema, Gamend.Groups.Group})
  # The slug follows the name until it is typed into.
  def handle_event("validate", %{"group" => params}, socket) do
    auto = Gamend.Slug.slugify(params["title"], "")

    params =
      if params["slug"] in [nil, "", socket.assigns.slug_auto],
        do: Map.put(params, "slug", auto),
        else: params

    changeset =
      %Group{}
      |> Groups.change_group(Map.take(params, @fields))
      |> Map.put(:action, :validate)

    {:noreply, socket |> assign(:slug_auto, auto) |> assign_form(changeset)}
  end

  event("create", group: {:schema, Gamend.Groups.Group})
  # A slug left as the name made it is the context's to pick, `-2` when the
  # maker has one of that name already.
  def handle_event("create", %{"group" => params}, socket) do
    params = Map.take(params, @fields)

    params =
      if params["slug"] == socket.assigns.slug_auto, do: Map.delete(params, "slug"), else: params

    case Groups.create_group(socket.assigns.user.id, params) do
      {:ok, group} ->
        # A picked image is its icon now that it has an id.
        {socket, group, error} = GroupIconUpload.save(socket, socket.assigns.user, group)
        send(self(), {__MODULE__, {:created, group}})
        socket = if error, do: put_flash(socket, :error, error), else: socket
        {:noreply, assign(socket, :open?, false)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, Map.put(changeset, :action, :insert))}

      {:error, reason} ->
        {:noreply, assign(socket, :error, LiveHelpers.failure_message(gettext("Failed"), reason))}
    end
  end

  defp assign_form(socket, changeset), do: assign(socket, :form, to_form(changeset, as: :group))

  # Not `@form[:icon_url]` in the template: LiveView redraws that only when the
  # icon itself changes, and the colour chosen with no icon picked is a field
  # of its own, so the picker would go on drawing the old one.
  defp icon_field(form), do: form[:icon_url]

  # The name the slug follows: the maker's username, when the page gave it.
  defp owner(user) do
    case Map.get(user, :username) do
      username when is_binary(username) and username != "" -> username
      _none -> nil
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <div
        :if={@open?}
        class="modal modal-open"
        role="dialog"
        aria-modal="true"
        aria-labelledby={"#{@id}-title"}
        phx-window-keydown="close"
        phx-key="Escape"
        phx-target={@myself}
      >
        <div class="modal-box">
          <.pop_head
            title={gettext("New group")}
            title_id={"#{@id}-title"}
            phx-click="close"
            phx-target={@myself}
          />
          <.form
            for={@form}
            id={"#{@id}-form"}
            phx-change="validate"
            phx-submit="create"
            phx-target={@myself}
            class="mt-4 space-y-3"
          >
            <div>
              <.input
                field={@form[:title]}
                type="text"
                label={gettext("Name")}
                autocomplete="off"
                phx-debounce="300"
                phx-mounted={JS.focus()}
              />
              <div class="mt-1 flex justify-end">
                <button
                  id={"#{@id}-random-name"}
                  type="button"
                  class="btn btn-ghost btn-xs"
                  phx-click="random_name"
                  phx-target={@myself}
                >
                  <.icon name="hero-sparkles-solid" class="size-3.5" />
                  {gettext("Another name")}
                </button>
              </div>
            </div>
            <div>
              <.input
                field={@form[:slug]}
                type="text"
                label={gettext("Slug")}
                autocomplete="off"
              />
              <p :if={owner(@user)} class="mt-1 text-xs text-muted font-mono">
                {owner(@user)}/{@form[:slug].value}
              </p>
            </div>
            <GroupIconUpload.field
              id={"#{@id}-icon"}
              field={icon_field(@form)}
              uploads={@group_icon_upload? && @uploads}
              cancel="cancel_icon"
              target={@myself}
            />
            <div :if={length(@types) > 1}>
              <.input
                field={@form[:type]}
                type="select"
                label={gettext("Type")}
                options={GroupLabels.type_options(@types)}
              />
              <p class="mt-1 text-xs text-muted">{GroupLabels.types_hint(@types)}</p>
            </div>
            <p :if={@error} class="text-sm text-error">{@error}</p>
            <div class="modal-action">
              <button
                type="button"
                class="btn btn-ghost btn-sm"
                phx-click="close"
                phx-target={@myself}
              >
                <.icon name="hero-x-mark-solid" class="size-4" />
                {gettext("Cancel")}
              </button>
              <button type="submit" class="btn btn-primary btn-sm">
                <.icon name="hero-plus-solid" class="size-4" />
                {gettext("Create")}
              </button>
            </div>
          </.form>
        </div>
        <div class="modal-backdrop" phx-click="close" phx-target={@myself}></div>
      </div>
    </div>
    """
  end

  attr :target, :string, required: true, doc: "the dialog's DOM id, with its `#`"
  attr :id, :string, default: nil
  attr :class, :string, default: "btn btn-ghost btn-sm"

  @doc "The button that opens the dialog: New team, or New group."
  def open_button(assigns) do
    ~H"""
    <button type="button" id={@id} class={@class} phx-click="open" phx-target={@target}>
      <.icon name="hero-plus-solid" class="size-4" />
      {gettext("New group")}
    </button>
    """
  end
end
