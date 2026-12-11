defmodule GamendWeb.AdminSelection do
  @moduledoc """
  The rows ticked for a bulk action on an admin list (`:selected_ids`, a
  `MapSet` of ids): one tick, the head's tick-all, and the trim to the rows
  still on the page after a reload.
  """

  import Phoenix.Component, only: [assign: 3]

  @doc "Tick or untick `id`, then keep only the page's `ids`."
  @spec toggle(Phoenix.LiveView.Socket.t(), term(), [term()]) :: Phoenix.LiveView.Socket.t()
  def toggle(socket, id, ids) do
    id = to_string(id)
    selected = selected(socket)

    selected =
      if MapSet.member?(selected, id),
        do: MapSet.delete(selected, id),
        else: MapSet.put(selected, id)

    socket |> assign(:selected_ids, selected) |> keep(ids)
  end

  @doc "Tick every row of the page, or none when all already are."
  @spec toggle_all(Phoenix.LiveView.Socket.t(), [term()]) :: Phoenix.LiveView.Socket.t()
  def toggle_all(socket, ids) do
    all? = ids != [] and MapSet.size(selected(socket)) == length(ids)
    assign(socket, :selected_ids, if(all?, do: MapSet.new(), else: MapSet.new(ids)))
  end

  @doc "Keep only the ticks on rows the page still shows (`ids`)."
  @spec keep(Phoenix.LiveView.Socket.t(), [term()]) :: Phoenix.LiveView.Socket.t()
  def keep(socket, ids) when is_list(ids),
    do: assign(socket, :selected_ids, MapSet.intersection(selected(socket), MapSet.new(ids)))

  defp selected(socket), do: socket.assigns[:selected_ids] || MapSet.new()
end
