defmodule GamendWeb.MinifiedTransformTest do
  use ExUnit.Case, async: true

  # `translate`, `scale` or `rotate` and `transform` never share a rule.
  # Tailwind's `--minify`, which only a deploy runs, makes one property of
  # them: `translate: none; transform: none` is left as `transform:none`, so
  # the `translate` it was to undo stays, and `transform: none; translate:
  # none` becomes `transform:translate(0)`, which is a transform (a box its
  # `fixed` children are placed in). The dim of an open menu shrank to its
  # button while the mouse was held, on deployed sites alone (2026-12-19).
  @css Path.expand("../../assets/css/**/*.css", __DIR__)

  @transform ~r/(?<![\w-])transform\s*:/
  @single ~r/(?<![\w-])(?:translate|scale|rotate)\s*:/

  test "no rule sets transform beside translate, scale or rotate" do
    css = Path.wildcard(@css)
    refute Enum.empty?(css)

    offenders =
      for path <- css,
          rule <- rules(File.read!(path)),
          Regex.match?(@transform, rule) and Regex.match?(@single, rule),
          do: "#{Path.relative_to_cwd(path)}: #{rule |> String.split() |> Enum.join(" ")}"

    assert offenders == [],
           """
           The minifier makes one property of these, and drops or applies the rest:

           #{Enum.join(offenders, "\n")}

           Set translate, scale and rotate alone, or everything in transform.
           """
  end

  test "the scan finds the pair in either order, and not in comments" do
    pair? = fn css ->
      Enum.any?(rules(css), &(Regex.match?(@transform, &1) and Regex.match?(@single, &1)))
    end

    assert pair?.("a { translate: none; transform: none; }")
    assert pair?.("@media print { a { transform: none; scale: 1; } }")
    refute pair?.("a { translate: none; } b { transform: none; }")
    refute pair?.("a { /* no transform: here */ translate: none; }")
    refute pair?.("a { text-transform: none; translate: none; }")
  end

  # The innermost `{ … }` blocks, comments left out.
  defp rules(css) do
    css = Regex.replace(~r{/\*.*?\*/}s, css, "")
    for [rule] <- Regex.scan(~r/[^{};]*\{[^{}]*\}/, css), do: rule
  end
end
