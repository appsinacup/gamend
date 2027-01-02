# `Gamend.Friends.Standing`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/friends/standing.ex#L1)

What another player is to a reader (`Gamend.Friends.standing/2`):
`blocked`, the reader blocked them; `friend`; `sent`, the reader's friend
request waits; else `none`, which is also what a player who blocked the
reader is: they are not told. `all/0` runs from the one that says least
to the one that says most: where a pair holds a row each way, the later
stands.

# `t`

```elixir
@type t() :: String.t()
```

# `all`

```elixir
@spec all() :: [t()]
```

Every value.

# `blocked`
*macro* 

# `friend`
*macro* 

# `none`
*macro* 

# `sent`
*macro* 

---

*Consult [api-reference.md](api-reference.md) for complete listing*
