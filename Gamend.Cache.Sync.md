# `Gamend.Cache.Sync`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/cache/sync.ex#L1)

Applies cache invalidations broadcast by other app instances.

`Gamend.Cache.invalidate/1` deletes a key locally and broadcasts it on
`Gamend.Cache.invalidation_topic/0`; each other node evicts the key from
its L1 so all instances converge immediately instead of waiting for the
entry's TTL. Events originating on this node are skipped — the caller
already deleted the key locally.

The eviction is made by PubSub as it delivers the broadcast
(`Phoenix.PubSub.Sender`), not by this process from its mailbox: PubSub
hands on one sender's broadcasts in order, so a write that evicts and then
announces itself is evicted here before any page here hears of it. Left to
a mailbox, the page could read first and draw the old value, with nothing
after to tell it to read again. This process only holds the subscription.

# `child_spec`

Returns a specification to start this module under a supervisor.

See `Supervisor`.

# `start_link`

---

*Consult [api-reference.md](api-reference.md) for complete listing*
