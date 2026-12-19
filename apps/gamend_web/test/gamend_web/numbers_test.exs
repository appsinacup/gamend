defmodule GamendWeb.NumbersTest do
  # A count as the reader's locale writes it. Counts were printed bare
  # ("8521 words") and the world map grouped every locale with a dot.
  use ExUnit.Case, async: true

  alias GamendWeb.Numbers

  test "grouped by the locale's separator" do
    assert Numbers.format(8521, "en") == "8,521"
    assert Numbers.format(8521, "de") == "8.521"
    assert Numbers.format(8521, "ro") == "8.521"
    assert Numbers.format(8521, "fr") == "8 521"
    assert Numbers.format(8521, "ru") == "8 521"
    assert Numbers.format(1_234_567, "en") == "1,234,567"
    assert Numbers.format(1_234_567, "pt-BR") == "1.234.567"
  end

  test "Spanish, Polish and Portuguese leave four digits whole" do
    assert Numbers.format(8521, "es") == "8521"
    assert Numbers.format(12_345, "es") == "12.345"
    assert Numbers.format(8521, "pl") == "8521"
    assert Numbers.format(8521, "pt") == "8521"
  end

  test "small numbers, negatives, an unknown locale and a non-number" do
    assert Numbers.format(999, "en") == "999"
    assert Numbers.format(-8521, "en") == "-8,521"
    assert Numbers.format(8521, "xx") == "8,521"
    assert Numbers.format(8521, nil) == "8,521"
    assert Numbers.format("8521", "en") == "8521"
  end

  test "in_text groups an ngettext count in place" do
    Gettext.put_locale(GamendWeb.GettextSync.host_backend(), "en")
    assert Numbers.in_text("8521 words", 8521) == "8,521 words"
    assert Numbers.in_text("12 words", 12) == "12 words"
  end
end
