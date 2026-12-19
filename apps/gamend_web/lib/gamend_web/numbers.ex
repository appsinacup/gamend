defmodule GamendWeb.Numbers do
  @moduledoc """
  A whole number as the reader's locale writes it: `8,521` in English,
  `8.521` in German, `8 521` in French. Counts were printed bare ("8521
  words"), and the world map grouped populations with a dot in every locale.

  The separators and the minimum grouping are CLDR's (latin digits): Spanish,
  Polish, Portuguese and Bulgarian leave a four-digit number whole (`8521`)
  and group from five (`12.345`). No CLDR library is in the build for one
  table, so the table is here; a locale it does not name reads as English.
  """

  # locale => {group separator, minimum grouping digits}
  @nbsp "\u00A0"
  @narrow_nbsp "\u202F"
  @groups %{
    "ar" => {",", 1},
    "bg" => {@nbsp, 2},
    "cs" => {@nbsp, 1},
    "da" => {".", 1},
    "de" => {".", 1},
    "el" => {".", 1},
    "en" => {",", 1},
    "es" => {".", 2},
    "fi" => {@nbsp, 1},
    "fr" => {@narrow_nbsp, 1},
    "hu" => {@nbsp, 1},
    "id" => {".", 1},
    "it" => {".", 1},
    "ja" => {",", 1},
    "ko" => {",", 1},
    "nl" => {".", 1},
    "no" => {@nbsp, 1},
    "pl" => {@nbsp, 2},
    "pt" => {@nbsp, 2},
    "pt_BR" => {".", 1},
    "ro" => {".", 1},
    "ru" => {@nbsp, 1},
    "sv" => {@nbsp, 1},
    "th" => {",", 1},
    "tr" => {".", 1},
    "uk" => {@nbsp, 1},
    "vi" => {".", 1},
    "zh_CN" => {",", 1},
    "zh_TW" => {",", 1}
  }

  @doc """
  `n` grouped for `locale` (the reader's, `GamendWeb.GettextSync`, by
  default). Anything not an integer is returned as it came.
  """
  @spec format(term(), String.t() | nil) :: term()
  def format(n, locale \\ GamendWeb.GettextSync.current_locale())

  def format(n, locale) when is_integer(n) and n < 0, do: "-" <> format(-n, locale)

  def format(n, locale) when is_integer(n) do
    {separator, min_grouping} = Map.get(@groups, normalize(locale), {",", 1})
    digits = Integer.to_string(n)

    if String.length(digits) < 3 + min_grouping do
      digits
    else
      digits
      |> String.graphemes()
      |> Enum.reverse()
      |> Enum.chunk_every(3)
      |> Enum.map_join(separator, &Enum.join/1)
      |> String.reverse()
    end
  end

  def format(other, _locale), do: other

  @doc """
  `n` short, where a number has 60 px (a wallet in a phone's bar):
  grouped in full under 10,000 (`format/2`; 1,240 coins matters), then
  `12.5K`, `125K`, `1.2M`, one decimal under 100. Anything not an integer is returned as it came.
  """
  @spec short(term(), String.t() | nil) :: term()
  def short(n, locale \\ GamendWeb.GettextSync.current_locale())

  def short(n, locale) when is_integer(n) and n < 0, do: "-" <> short(-n, locale)
  def short(n, locale) when is_integer(n) and n < 10_000, do: format(n, locale)
  def short(n, _locale) when is_integer(n) and n < 1_000_000, do: scaled(n / 1_000, "K")
  def short(n, _locale) when is_integer(n), do: scaled(n / 1_000_000, "M")
  def short(other, _locale), do: other

  defp scaled(x, unit) when x < 100 do
    text = x |> Float.round(1) |> :erlang.float_to_binary(decimals: 1)
    String.replace_suffix(text, ".0", "") <> unit
  end

  defp scaled(x, unit), do: Integer.to_string(round(x)) <> unit

  @doc """
  `text` with `n` written grouped: for an `ngettext` result, where `%{count}`
  is always the bare number (Gettext puts `n` there and ignores a `count`
  binding). Only the first occurrence, which is the count's.
  """
  @spec in_text(String.t(), integer()) :: String.t()
  def in_text(text, n) when is_binary(text) and is_integer(n) do
    digits = Integer.to_string(n)

    case format(n) do
      ^digits -> text
      grouped -> String.replace(text, digits, grouped, global: false)
    end
  end

  def in_text(text, _n), do: text

  # `pt-BR` and `pt_BR` alike; a region the table lacks reads as its language.
  defp normalize(nil), do: "en"

  defp normalize(locale) do
    locale = String.replace(locale, "-", "_")

    if Map.has_key?(@groups, locale), do: locale, else: locale |> String.split("_") |> hd()
  end
end
