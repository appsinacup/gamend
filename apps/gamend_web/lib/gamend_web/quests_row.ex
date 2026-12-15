defmodule GamendWeb.QuestsRow do
  @moduledoc """
  The reader's quests as one row: what `GET /api/v1/me/quests` lists them,
  under `"quests"`, so a client that subscribes has them from its
  subscription's answer and each change after, with no read of its own.

  A host offers it by declaring it (`Gamend.KV.Computed`), its owner's only:

      config :gamend_core, :computed_rows, %{
        "quests" => %{value: {GamendWeb.QuestsRow, :row}, access: :owner_only}
      }

  It is read in the language of the process that reads it, so a host whose
  readers have a language of their own wraps `row/1` in it
  (`Gettext.with_locale/2`) and names `"preferences"` in the row's `from`,
  so a reader's change of language reads it again. The user channel reads it again for a socket
  subscribed to it whenever that user's quest moves (`quest_progress`,
  `quest_completed`, `quest_claimed`). What else moves the list (a day's
  reset, a change of definitions, what the host says of a quest) the host
  says itself: `Gamend.KV.refresh/2` of `key/0`.

  Groups are collapsed, as the API lists them with no `group`: one entry a
  group, with its size. The most quests a row holds is core's page cap.
  """

  alias Gamend.Quests
  alias GamendWeb.Api.V1.QuestController

  @key "quests"
  @most 200

  @doc "The row's key."
  @spec key() :: String.t()
  def key, do: @key

  @doc """
  The row for the user in `scope`: `%{"quests" => [...]}`, each as the API's
  JSON, or nil with no user.
  """
  @spec row(%{user_id: String.t() | nil}) :: map() | nil
  def row(%{user_id: id}) when is_binary(id) do
    %{entries: entries} = Quests.user_quest_page(id, page: 1, page_size: @most)

    # The API's JSON, not its structs: a row is pushed as it is.
    quests =
      entries
      |> Enum.map(&QuestController.serialize_entry(&1, id))
      |> Jason.encode!()
      |> Jason.decode!()

    %{@key => quests}
  end

  def row(_scope), do: nil
end
