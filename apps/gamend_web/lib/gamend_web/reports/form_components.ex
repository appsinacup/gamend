defmodule GamendWeb.Reports.FormComponents do
  @moduledoc """
  What every report's form asks with (`/report`'s,
  `GamendWeb.PlayerWindow`'s): what is wrong, the kind's topics as chips
  (`topics/1`), and the words (`description/1`). Inside the caller's own
  `<form>`; the fields are `topic` and `description`, read back with
  `topic/3` and `description/2`.
  """
  use Phoenix.Component
  use Gettext, backend: GamendWeb.Gettext

  import GamendWeb.CoreComponents, only: [icon: 1]

  alias Gamend.Reports
  alias Gamend.Reports.Report
  alias GamendWeb.Reports.KindUI

  attr :kind, :atom, required: true, doc: "the `Gamend.Reports.Kind`"
  attr :ui, :atom, default: nil, doc: "its `GamendWeb.Reports.KindUI`, if it has one"
  attr :topic, :string, default: nil, doc: "the one picked"

  @doc "What is wrong: the kind's topics, one picked. Nothing for a kind with none."
  def topics(assigns) do
    ~H"""
    <fieldset :if={@kind.topics() != []} class="space-y-2">
      <legend class="font-semibold">{gettext("What is wrong")}</legend>
      <div class="flex flex-wrap gap-2" data-btn-keep>
        <label
          :for={topic <- @kind.topics()}
          class={["btn btn-sm", if(@topic == topic, do: "btn-primary", else: "btn-surface")]}
        >
          <input type="radio" name="topic" value={topic} checked={@topic == topic} class="sr-only" />
          <.icon
            :if={KindUI.topic_icon(@ui, topic)}
            name={KindUI.topic_icon(@ui, topic)}
            class="size-4"
          />
          {KindUI.topic_label(@ui, topic)}
        </label>
      </div>
    </fieldset>
    """
  end

  attr :kind, :atom, required: true, doc: "the `Gamend.Reports.Kind`"
  attr :topic, :string, default: nil, doc: "the one picked: some ask for the words"
  attr :description, :string, required: true
  attr :rows, :integer, default: 4
  attr :placeholder, :string, default: nil
  attr :rest, :global

  @doc "The words: what happened, asked for where the topic needs them."
  def description(assigns) do
    ~H"""
    <label class="fieldset">
      <span class="fieldset-label font-semibold">
        {if Reports.description_required?(@kind, @topic),
          do: gettext("What happened"),
          else: gettext("Details (optional)")}
      </span>
      <textarea
        name="description"
        rows={@rows}
        maxlength={Report.max_description()}
        placeholder={@placeholder}
        class="textarea w-full"
        {@rest}
      >{@description}</textarea>
    </label>
    """
  end

  @doc "The topic a form's `params` pick: one of the kind's, else `was`."
  @spec topic(module() | nil, map(), String.t() | nil) :: String.t() | nil
  def topic(nil, _params, was), do: was

  def topic(kind, params, was),
    do: if(params["topic"] in kind.topics(), do: params["topic"], else: was)

  @doc "The words a form's `params` hold, cut to a report's length; `was` with none."
  @spec description(map(), String.t()) :: String.t()
  def description(%{"description" => text}, _was) when is_binary(text),
    do: String.slice(text, 0, Report.max_description())

  def description(_params, was), do: was
end
