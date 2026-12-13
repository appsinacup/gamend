defmodule GamendWeb.TransformMotionTest do
  use ExUnit.Case, async: true

  # No transform eases on a box among the page: Safari keeps the background
  # icons' drift on layers and groups the page over them into layers too; a
  # transform (`transform`, `translate`, `scale`, `rotate`) that starts
  # easing makes a new layer, the page is grouped again, and every box
  # beside it lands a pixel off until it ends. The dictionary's cards all
  # jumped on each hover (2026-12-13), after two fixes that kept the eased
  # `translate`.
  #
  # A move eases by `top`/`left` (`card-hover`), or changes at once (core's
  # `transition` and `transition-all` leave transforms out), or its box has
  # its layer from the first paint: `will-change` in the same rule. A box
  # over the page (a dialog in the top layer) says so with a `motion-ok:`
  # comment in its rule. Hosts carry the same test.
  #
  # A keyframe move plays the same way: a `@keyframes` that moves by a
  # transform needs a `motion-ok:` comment in it or just above it (one
  # that runs forever from the first paint, or one over the page).
  #
  # A source scan, so a class built from pieces slips past it.
  @roots [
    {Path.expand("../../lib", __DIR__), "**/*.{ex,heex}"},
    {Path.expand("../../assets/js", __DIR__), "**/*.js"},
    {Path.expand("../../assets/vendor", __DIR__), "gamend.js"},
    {Path.expand("../../assets/css", __DIR__), "**/*.css"}
  ]

  @moves ~r/\b(?:transform|translate|scale|rotate|all)\b/

  # A declaration: `transition: …`, `transition-property: …`, or the same
  # as a plugin's JS object key.
  @declaration ~r/["']?\btransition(?:-property)?["']?\s*:\s*["'`]?([^;"'`{}]*)/

  # A class: `transition-transform`, or `transition-[…]` naming a transform.
  @class ~r/(?<![\w-])transition-(?:transform\b|\[[^\]]*\b(?:transform|translate|scale|rotate|all)\b[^\]]*\])/

  # Script: `style.transition = "transform …"`, `.animate([{ transform: …`.
  @script ~r/\.style\.transition\s*=\s*["'`][^"'`]*\b(?:transform|translate|scale|rotate|all)\b|\.animate\(\s*\[\s*\{[^}]*\b(?:transform|translate|scale|rotate)\s*:/

  # `@keyframes name {` in a stylesheet; a property that moves by a transform.
  @keyframes ~r/@keyframes\s+[\w-]+\s*\{/
  @keyframe_move ~r/(?<![\w-])(?:transform|translate|scale|rotate)\s*:/

  # Core's `.transition` and `.transition-all` leave transforms out from
  # outside a layer (`gamend.css`). `@apply` copies Tailwind's own list, and
  # a variant beside one (`motion-reduce:transition-none`) would lose to it.
  @plain ~S"(?<![\w:\[-])transition(?:-all)?(?![\w\[(-])"
  @apply Regex.compile!("@apply[^;\\n]*" <> @plain)
  @plain_class Regex.compile!(@plain)
  @variant ~r/[\w\]-]:transition\b/

  test "no transform eases on a box among the page" do
    offenders =
      for {root, glob} <- @roots,
          path <- Path.wildcard(Path.join(root, glob)),
          offender <- offenders(path),
          do: offender

    assert offenders == [],
           """
           A transform eases (Safari shifts the page around it a pixel while it moves):

           #{Enum.join(offenders, "\n")}

           Move it by top/left, let it change at once, or give its box a
           layer from the first paint (will-change in the same rule). A box
           over the page says so in its rule: /* motion-ok: why */.
           """
  end

  defp offenders(path) do
    text = File.read!(path)
    rel = Path.relative_to_cwd(path)

    declarations =
      for [{at, len}, {vat, vlen}] <- Regex.scan(@declaration, text, return: :index),
          Regex.match?(@moves, binary_part(text, vat, vlen)),
          block = block(text, at),
          not (block =~ "will-change" or block =~ "motion-ok"),
          do: line(rel, text, at, len)

    classes =
      for [{at, len}] <- Regex.scan(@class, text, return: :index),
          not motion_ok_near?(text, at),
          do: line(rel, text, at, len)

    scripts =
      for [{at, len}] <- Regex.scan(@script, text, return: :index),
          not motion_ok_near?(text, at),
          do: line(rel, text, at, len)

    applies =
      for [{at, len}] <- Regex.scan(@apply, text, return: :index),
          do: line(rel, text, at, len) <> "  (@apply transition: name the properties)"

    pairs =
      for {l, n} <- text |> String.split("\n") |> Enum.with_index(1),
          Regex.match?(@plain_class, l) and Regex.match?(@variant, l),
          do: "#{rel}:#{n}  #{String.trim(l)}  (transition beside a transition variant)"

    keyframes =
      for [{at, len}] <- Regex.scan(@keyframes, text, return: :index),
          body = block(text, at + len),
          Regex.match?(@keyframe_move, body),
          not (body =~ "motion-ok" or since_last_rule(text, at) =~ "motion-ok"),
          do: line(rel, text, at, len) <> "  (a keyframe move by a transform)"

    declarations ++ classes ++ scripts ++ applies ++ pairs ++ keyframes
  end

  # The innermost `{ … }` around a position: the rule a declaration is in.
  defp block(text, at) do
    before = binary_part(text, 0, at)
    open = open_brace(before, byte_size(before) - 1, 0)
    close = close_brace(text, at, 0)
    if open && close, do: binary_part(text, open, close - open + 1), else: ""
  end

  defp open_brace(_text, i, _depth) when i < 0, do: nil

  defp open_brace(text, i, depth) do
    case :binary.at(text, i) do
      ?{ when depth == 0 -> i
      ?{ -> open_brace(text, i - 1, depth - 1)
      ?} -> open_brace(text, i - 1, depth + 1)
      _ -> open_brace(text, i - 1, depth)
    end
  end

  defp close_brace(text, i, _depth) when i >= byte_size(text), do: nil

  defp close_brace(text, i, depth) do
    case :binary.at(text, i) do
      ?} when depth == 0 -> i
      ?} -> close_brace(text, i + 1, depth - 1)
      ?{ -> close_brace(text, i + 1, depth + 1)
      _ -> close_brace(text, i + 1, depth)
    end
  end

  # A class or script line is let be by `motion-ok` on it or the line above.
  defp motion_ok_near?(text, at) do
    lines = text |> binary_part(0, at) |> String.split("\n")

    lines |> Enum.take(-2) |> Enum.join("\n") =~ "motion-ok" or
      line_at(text, at) =~ "motion-ok"
  end

  # What sits between the rule before and a position: the comment above it.
  defp since_last_rule(text, at) do
    text |> binary_part(0, at) |> String.split("}") |> List.last()
  end

  defp line_at(text, at) do
    rest = binary_part(text, at, byte_size(text) - at)
    [head | _] = String.split(rest, "\n", parts: 2)
    head
  end

  defp line(rel, text, at, _len) do
    n = text |> binary_part(0, at) |> String.split("\n") |> length()
    start = text |> binary_part(0, at) |> String.split("\n") |> List.last()
    "#{rel}:#{n}  #{String.trim(start <> line_at(text, at))}"
  end
end
