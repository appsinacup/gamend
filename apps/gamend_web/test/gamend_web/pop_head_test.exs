defmodule GamendWeb.PopHeadTest do
  use ExUnit.Case, async: true

  # Every popup, menu panel and confirmation closes the same way: `pop_head/1`
  # opens it, its title at the start and the X at the end (`pop_close/1` in a
  # window's corner), so nobody looks for the way out (user, 2026-12-31).
  # Hosts carry the same test.
  #
  # One whose X is its own (a search box's) says so near its start:
  # `pop-ok: why`.
  #
  # A source scan: a popup is a `<dialog>`, a `modal-box`, a `popover` or a
  # `role="dialog"`, and its head is within @near lines of it.
  @roots [{Path.expand("../../lib", __DIR__), "**/*.{ex,heex}"}]
  @near 45

  @popup ~r/(?<!`)<dialog\b|class=(?:"|\{\[")modal-box|^\s*popover\s*$|<div [^>]*\spopover\s|role="(?:alert)?dialog"/
  @head ~r/<\.pop_(?:head|close)\b|title_row|pop-ok:/

  test "every popup opens with the shared head and its X" do
    offenders =
      for {root, glob} <- @roots,
          path <- Path.wildcard(Path.join(root, glob)),
          lines = path |> File.read!() |> String.split("\n"),
          {line, n} <- Enum.with_index(lines, 1),
          Regex.match?(@popup, line),
          near = lines |> Enum.slice(max(n - 4, 0), @near) |> Enum.join("\n"),
          not Regex.match?(@head, near),
          do: "#{Path.relative_to_cwd(path)}:#{n}  #{String.trim(line)}"

    assert offenders == [],
           """
           A popup without the shared head:

           #{Enum.join(offenders, "\n")}

           Open it with <.pop_head title={...} phx-click="..." />.
           """
  end
end
