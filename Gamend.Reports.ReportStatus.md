# `Gamend.Reports.ReportStatus`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/reports/report_status.ex#L1)

A report's statuses. `open` is the only unresolved one. A report about
content closes as `fixed`, `wontfix` or `duplicate`, one about a player as
`actioned` or `dismissed` (`c:Gamend.Reports.Kind.closing/0`).

# `t`

```elixir
@type t() :: String.t()
```

# `actioned`
*macro* 

# `all`

```elixir
@spec all() :: [t()]
```

Every value.

# `dismissed`
*macro* 

# `duplicate`
*macro* 

# `fixed`
*macro* 

# `open`
*macro* 

# `taken`
*macro* 

Never stored: what a filing answers when the report's kind took it
elsewhere (`c:Gamend.Reports.Kind.take/1`), so no row exists.

# `wontfix`
*macro* 

---

*Consult [api-reference.md](api-reference.md) for complete listing*
