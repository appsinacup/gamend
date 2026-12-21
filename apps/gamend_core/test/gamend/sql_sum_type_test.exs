defmodule Gamend.SqlSumTypeTest do
  @moduledoc """
  Every SQL `sum`/`avg` of a column says its Elixir type with `type/2`.

  Postgres sums a `bigint` column as `numeric`, and averages any column as
  `numeric`, which Postgrex hands back as a `Decimal`; SQLite, which the
  tests run on, hands back an integer. A host's boot crashed on 2026-12-20
  that way: a `sum(r.score)` over a `bigint` came back `Decimal.new("1")`
  and the code it was passed to refused it. No test could see it.

  So the type is said in the query, `type(sum(r.score), :integer)` (Postgres
  `::bigint`, SQLite `CAST(... AS INTEGER)`), and the same value comes back
  on both. `Repo.aggregate/3` with `:sum` or `:avg` cannot say it: write the
  query with `select: type(sum(...), ...)` instead.

  A column is `r.score`, `field(r, ^name)` or a `fragment(...)` (a `CASE` over
  a `bigint` sums to `numeric` too). Scans core's and web's `lib/` and core's
  migrations.
  """
  use ExUnit.Case, async: true

  @apps Path.expand("../../..", __DIR__)

  @globs [
    "gamend_core/lib/**/*.ex",
    "gamend_core/priv/repo/migrations/*.exs",
    "gamend_web/lib/**/*.ex"
  ]

  @aggregates [:sum, :avg]

  test "every sum and avg of a column is typed" do
    offenders =
      for glob <- @globs,
          path <- Path.wildcard(Path.join(@apps, glob)),
          line <- path |> File.read!() |> Code.string_to_quoted!(columns: false) |> scan(),
          do: "  #{Path.relative_to(path, @apps)}:#{line}"

    assert offenders == [],
           """
           These sum or average a column without saying its type:

           #{Enum.join(offenders, "\n")}

           Postgres answers a Decimal where SQLite (the tests) answers an
           integer. Wrap it: `type(sum(r.score), :integer)`, or
           `type(coalesce(sum(c.amount), 0), :integer)`; a window,
           `type(over(sum(r.score), :owner), :integer)`. For
           `Repo.aggregate(q, :sum, :field)` write the query's own
           `select:` with `type/2`.
           """
  end

  test "the scan finds the shapes it bans and passes the typed ones" do
    bad = """
    from(r in R, select: {r.user_id, sum(r.score)})
    from(r in R, select: coalesce(avg(field(r, ^f)), 0))
    from(e in E, select: sum(fragment("CASE WHEN ? > 0 THEN ? ELSE 0 END", e.delta, e.delta)))
    from(r in R, select: over(sum(r.score), :owner))
    Repo.aggregate(q, :sum, :credits)
    """

    good = """
    from(r in R, select: {r.user_id, type(sum(r.score), :integer)})
    from(r in R, select: type(coalesce(sum(r.score), 0), :integer))
    from(r in R, select: type(over(sum(r.score), :owner), :integer))
    from(e in E, select: sum(type(fragment("(? ->> ?)", e.dims, ^f), :float)))
    Enum.sum(list)
    DayLog.sum(entries)
    sum(rows, :recent, [:written])
    Repo.aggregate(q, :count)
    """

    assert bad |> Code.string_to_quoted!() |> scan() |> length() == 5
    assert good |> Code.string_to_quoted!() |> scan() == []
  end

  # Lines of every untyped column aggregate under `ast`.
  defp scan(ast), do: ast |> walk(false, []) |> Enum.reverse()

  defp walk({:type, _meta, [expr, _type]}, _typed?, acc), do: walk(expr, true, acc)

  defp walk({fun, meta, [arg]} = node, typed?, acc) when fun in @aggregates do
    acc = if column?(arg) and not typed?, do: [meta[:line] | acc], else: acc
    walk_children(node, typed?, acc)
  end

  defp walk({{:., _, [_repo, :aggregate]}, meta, [_query, op | _]} = node, typed?, acc)
       when op in @aggregates,
       do: walk_children(node, typed?, [meta[:line] | acc])

  defp walk(node, typed?, acc), do: walk_children(node, typed?, acc)

  defp walk_children({left, _meta, args}, typed?, acc) when is_list(args),
    do: Enum.reduce(args, walk(left, typed?, acc), &walk(&1, typed?, &2))

  defp walk_children({left, right}, typed?, acc), do: walk(right, typed?, walk(left, typed?, acc))

  defp walk_children(list, typed?, acc) when is_list(list),
    do: Enum.reduce(list, acc, &walk(&1, typed?, &2))

  defp walk_children(_leaf, _typed?, acc), do: acc

  # `r.score` (a binding's field), `field(r, ^name)` or `fragment(...)`.
  defp column?({{:., _, [{binding, _, ctx}, field]}, _, []})
       when is_atom(binding) and is_atom(ctx) and is_atom(field),
       do: true

  defp column?({:field, _, [_binding, _name]}), do: true
  defp column?({:fragment, _, [_sql | _]}), do: true
  defp column?(_other), do: false
end
