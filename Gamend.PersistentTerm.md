# `Gamend.PersistentTerm`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/persistent_term.ex#L1)

A `:persistent_term` filled on first use by one caller, whatever the crowd.

A value every request reads and nothing changes belongs in
`:persistent_term`: a read costs nothing and copies nothing. Writing one is
the opposite. `:persistent_term.put/2` of a key that already holds a term
schedules a scan of every process on the node, the puts wait in line one
behind the other, and a process still holding the old term gets a copy of
it. A plain check-then-put (`get`, miss, build, `put`) has no lock, so N
requests that miss together all build and all put: one new key and N-1
rewrites of it. After a restart every lazy value misses at once and every
open connection is back the same second. A site replayed 600 page requests
on a cold start, 100 at a time, and counted 1,266 rewrites; it had stood
still for minutes on that with 28,000 connections open (2026-12-26).

So a value filled on a request path is filled here:

  * `fill/3`: a hit costs one `get`. A miss takes a node-local lock on the
    key (`Gamend.Lock.Local`: waiters in order, released if the builder
    dies), reads again, builds, puts. The key is written once, as a new
    key, which schedules no scan; the callers that waited read it.
  * `fill_tagged/4`: the same for a value built from something that can
    change (a config, a generation, a file's fingerprint). It is kept with
    the tag it was built for and built again, by one caller, when the tag
    asked for is another: one rewrite a change, not one a request.

A build whose result must not be kept (nothing to read yet) says so with
`skip:` and is returned uncached, so the next miss builds again.

A fill inside a fill of another key is fine, in one direction: two keys
whose builds read each other would wait on each other.

A term written at boot or by an admin's action (a reload, a reset) keeps
its own `put`: nothing races it.

# `skip`

```elixir
@type skip() :: (term() -&gt; boolean())
```

Returns true for a built value that must not be kept.

# `fill`

```elixir
@spec fill(term(), (-&gt; value), [{:skip, skip()}]) :: value when value: term()
```

The term under `key`, or `build.()` stored under it by whichever caller got
there first. `skip:` (default: never) names the values to return unstored.

# `fill_tagged`

```elixir
@spec fill_tagged(term(), term(), (-&gt; value), [{:skip, skip()}]) :: value
when value: term()
```

The value kept under `key` for `tag`, or `build.()` stored for it by
whichever caller got there first: a value kept for another tag is built
again. `skip:` as in `fill/3`.

# `locked`

```elixir
@spec locked(term(), (-&gt; result)) :: result when result: term()
```

Run `fun` holding the fill lock for `key`, for a fill that writes several
terms at once: the caller checks and puts inside `fun`, and no other caller
fills the same key meanwhile. Reentrant within a process.

---

*Consult [api-reference.md](api-reference.md) for complete listing*
