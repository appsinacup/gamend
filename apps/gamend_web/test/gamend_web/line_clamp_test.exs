defmodule GamendWeb.LineClampTest do
  use ExUnit.Case, async: true

  # Text cut short past one line is `max-lines-2` (`vendor/gamend.js`), one
  # line `truncate`; never `line-clamp-*`. The clamp is `display:
  # -webkit-box`, which Safari lays out with its old box code: a clamped
  # label came out a pixel shorter while its link's colour changed, and the
  # sidebar rail's links jumped under a moving pointer (2026-12-10). Hosts
  # carry the same test.
  #
  # A source scan, so a class built from pieces slips past it.
  @roots [
    {Path.expand("../../lib", __DIR__), "**/*.{ex,heex}"},
    {Path.expand("../../assets/js", __DIR__), "**/*.js"},
    {Path.expand("../../assets/css", __DIR__), "**/*.css"}
  ]

  @clamp ~r/(?<![\w-])line-clamp-(?:\d|none|\[)|-webkit-line-clamp\s*:|display\s*:\s*-webkit-(?:inline-)?box|webkitLineClamp/

  test "text is never clamped with -webkit-box" do
    offenders =
      for {root, glob} <- @roots,
          path <- Path.wildcard(Path.join(root, glob)),
          {line, n} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          Regex.match?(@clamp, line),
          do: "#{Path.relative_to_cwd(path)}:#{n}  #{String.trim(line)}"

    assert offenders == [],
           """
           Text clamped with -webkit-box:

           #{Enum.join(offenders, "\n")}

           Use max-lines-2 (two lines) or truncate (one line).
           """
  end
end
