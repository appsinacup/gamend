![gamend banner](https://github.com/appsinacup/gamend/blob/main/priv/static/images/banner.png?raw=true)

# Gamend

**Open source Elixir game server with authentication, users, lobbies, groups, parties, friends, chat, notifications, quests, leaderboards, tournaments, payments, server scripting and an admin portal with HTTP, WebSocket, and WebRTC support and SDKs for Godot, Unity, Unreal, C++, C#, Rust, JavaScript/TypeScript and Balaur.**

Game + Backend = Gamend

[Discord](https://discord.com/invite/v649emcpAu) | [Guides](https://gamend.org/docs/setup) | [API Docs](https://gamend.org/api/docs) | [Elixir Docs](https://docs.gamend.org/) | [Starter Template](https://github.com/appsinacup/gamend_starter)

## What is Gamend?

A **backend for multiplayer games** — accounts, lobbies, chat, leaderboards and
everything else players expect around the game itself.

Your game still renders and simulates, but server-side scripting means real logic runs on the
server: hooks in Elixir fire on your events, so scoring, rewards, matchmaking
rules and validation are decided somewhere the player cannot edit. Background and
scheduled jobs run there too. Connect from Godot, Unity, Unreal, C++, C#, Rust,
JavaScript or Balaur, or over plain HTTP.

It is written in Elixir — the language behind Discord's messaging — which is why
one small server holds tens of thousands of connections. **You run it on your
own server**; there is no hosted service to buy.

## Performance

![Concurrent idle players by machine size, memory and monthly price, with Nakama's published figure for comparison](https://github.com/appsinacup/gamend/blob/main/priv/docs/images/sockets-by-memory.svg?raw=true)

Measured on Fly, one machine at a time, hardware read back off the machine
before load was applied. **37,854 concurrent idle players on one core with
3 GB**, against Nakama's published 20,277 on the same 1 vCPU / 3 GB configuration.

Full per-size tables, the operations breakdown, and how to reproduce any of it:
[Performance](https://gamend.org/docs/performance), 
[Load Testing](https://gamend.org/docs/load-testing)

## Features

- **Auth** — Email/password, magic link, OAuth (Discord, Google, Apple, Facebook, GitHub, Steam), JWT API tokens
- **Users** — Profiles, metadata, device tokens, account lifecycle
- **Lobbies** — Host-managed, max users, hidden/locked, passwords, real-time updates
- **Groups** — Public / private / hidden communities, roles, join requests, invites
- **Parties** — Ephemeral groups (2–32 players by default), invite-based, lobby integration
- **Friends** — Requests, accept/reject, blocking
- **Chat** — Lobby, group, party, and friend DMs with read cursors and unread counts
- **Notifications** — Typed notifications for all social events, read/unread, real-time delivery
- **Push Notifications** — FCM + APNs-direct mobile push, routed per device token; notifications reach offline players, with zero-config log delivery in dev
- **Quests / Progression** — One event-driven engine: achievements (permanent quests), daily/weekly quests, event windows, chains; exactly-once rewards into the economy; redemption codes and activation keys; resets on one server time zone
- **Leaderboards** — Global and per-user rankings
- **Tournaments** — Scheduled and recurring tournaments with brackets
- **Matchmaking** — Queues a party joins as one unit, ready checks, and Elo / Glicko-2 ratings for teams and free-for-alls
- **Results** — One record per play per player, with the events the game writes as it happens
- **Payments** — Stripe Checkout, Google Play, App Store, and Steam provider flows with receipt validation, webhooks, entitlements, refunds, and admin tools
- **Key-Value Store** — Server-side key-value storage with access control hooks, live subscriptions, and computed rows the server works out from other state
- **Server Scripting** — hooks on server events (login, lobby created, quest completed, etc.) in **Elixir**, **GDScript** (compiled, not interpreted), or any BEAM language
- **Background Jobs** — Durable, retryable background and scheduled (cron) jobs from server hooks, on Postgres or SQLite
- **Economy & Inventory** — Virtual-currency wallets (`gold`, `gems`, …) with an atomic, auditable ledger, plus item stacks (`health_potion`, …); server-authoritative grant/spend/consume with live balance updates
- **Client Logs** — A game's log lines in the same stream as the server's, by session, with per-device and per-screen frame vitals
- **Object Storage** — Avatar/UGC uploads with a pluggable backend: local disk or any S3-compatible service (AWS S3, Cloudflare R2, MinIO, …)
- **Admin Portal** — Built-in web dashboard for managing all resources

## Client SDKs

The Godot, Balaur, C++, C#, Unity and Rust SDKs and the Unreal plugin are rebuilt
on every change to `main` and attached to the [`latest` release](https://github.com/appsinacup/gamend/releases/tag/latest).

- [Godot SDK](https://gamend.org/docs/godot-sdk) — also on the [Godot Asset Library](https://godotengine.org/asset-library/asset/4510)
- [Balaur SDK](https://github.com/appsinacup/gamend/releases/download/latest/balaur_addons.zip) — Balaur Script modules for the Balaur engine, one per API area, with typed models and replies checked against the OpenAPI document
- [C++ SDK](https://gamend.org/docs/cpp-sdk) — C++17, pluggable transports, no exceptions or RTTI required
- [Unreal plugin](https://gamend.org/docs/unreal-sdk) — Unreal Engine 5, on the C++ SDK: a game instance subsystem, Blueprint nodes and realtime events (beta)
- [C# SDK](https://gamend.org/docs/csharp-sdk) — on [NuGet](https://www.nuget.org/packages/Gamend); netstandard2.1, pluggable transports, no threads or reflection
- [Unity SDK](https://gamend.org/docs/unity-sdk) — the C# SDK as a Unity package (`org.gamend.sdk`), WebGL included
- [Rust SDK](https://gamend.org/docs/rust-sdk) — on [crates.io](https://crates.io/crates/gamend); stable Rust, pluggable transports, core builds for wasm32
- [JavaScript SDK](https://gamend.org/docs/js-sdk) — on [npm](https://www.npmjs.com/package/@ughuuu/gamend), with TypeScript types
- [Elixir SDK](sdk/) — Stub modules for IDE autocomplete in custom hooks

## Download and run

No Elixir needed: install the server, then start it from a project folder (macOS on Apple silicon, Linux x86_64 and arm64).

```sh
curl -fsSL https://raw.githubusercontent.com/appsinacup/gamend/main/rel/install.sh | sh
mkdir my-game && cd my-game
gamend starter   # an example site to edit: theme, pages, a post, a guide
gamend start     # http://localhost:4000
```

`gamend starter website` gives you the gamend.org site instead. For end-to-end tests in CI, `uses: appsinacup/gamend/actions/setup-gamend@main` starts a server and sets `GAMEND_URL`. Guide: [Download and run](https://gamend.org/docs/standalone).

## Run Locally

### Prerequisites

- **Elixir 1.20 & Erlang/OTP 29** — see [`.tool-versions`](.tool-versions); with [asdf](https://asdf-vm.com/) just run `asdf install`
- **Rust** ([rustup](https://rustup.rs/)) — required to build the WebRTC native dependency (`ex_sctp`)
- **PostgreSQL** — optional. Dev uses SQLite by default; set `GAMEND_DB_URL` or `GAMEND_DB_POSTGRES_*` in `.env` to use Postgres instead. The adapter is chosen at compile time, so after changing these run `mix deps.clean gamend_core gamend_web --build` and recompile. (Docker: use the `-postgres` image tag or build with `GAMEND_DB_ADAPTER=postgres`.)

### First run

```sh
cp .env.example .env
mix setup
mix dev.start
```

Visit [localhost:4000](http://localhost:4000).

## Docker

```sh
# Single instance
docker compose up

# Multi-instance (2 apps + nginx + PostgreSQL + Redis). Once, first, put
# GAMEND_AUTH_SECRET_KEY_BASE and RELEASE_COOKIE in .env (docs: Scaling)
docker compose -f docker-compose.multi.yml up --scale app=2
```

## Deploy

See the [Deployment Tutorial](https://appsinacup.com/gamend-deploy/) and [Starter Template](https://github.com/appsinacup/gamend_starter) for production deployment on fly.io (~$5/month without Postgres).

## AI instructions file

This project has an [AGENTS.md](AGENTS.md) file you can use.

## Star History

<a href="https://www.star-history.com/?repos=appsinacup%2Fgamend&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=appsinacup/gamend&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=appsinacup/gamend&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=appsinacup/gamend&type=date&legend=top-left" />
 </picture>
</a>
