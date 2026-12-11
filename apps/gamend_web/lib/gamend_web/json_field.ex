defmodule GamendWeb.JsonField do
  @moduledoc """
  A JSON map shown or edited on an admin or settings page (metadata, a KV
  value): a short preview, the pretty text in a form, and the form's text
  read back into a map.
  """

  @doc "One line of the map, at most 2048 characters; empty for anything else."
  @spec preview(term()) :: String.t()
  def preview(map) when is_map(map), do: map |> Jason.encode!() |> String.slice(0, 2048)
  def preview(_value), do: ""

  @doc "The map as indented JSON for a form; `{}` for nil, empty or unencodable."
  @spec pretty(term()) :: String.t()
  def pretty(map) when is_map(map) and map_size(map) > 0 do
    case Jason.encode(map, pretty: true) do
      {:ok, json} -> json
      _ -> "{}"
    end
  end

  def pretty(_value), do: "{}"

  @doc """
  The form's `field` text read back into a map: blank is `%{}`, a JSON object
  its map, anything else `:error`. A missing field, or one already decoded,
  is left as it is.
  """
  @spec put_parsed(map(), String.t()) :: {:ok, map()} | :error
  def put_parsed(params, field) do
    case Map.get(params, field) do
      text when is_binary(text) ->
        case String.trim(text) do
          "" ->
            {:ok, Map.put(params, field, %{})}

          trimmed ->
            case Jason.decode(trimmed) do
              {:ok, map} when is_map(map) -> {:ok, Map.put(params, field, map)}
              _ -> :error
            end
        end

      _other ->
        {:ok, params}
    end
  end
end
