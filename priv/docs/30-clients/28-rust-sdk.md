---
icon: hero-wrench-screwdriver-solid
---

# Rust Client SDK

[crates.io](https://crates.io/crates/gamend) ·
[API reference](https://docs.rs/gamend) ·
[Download](https://github.com/appsinacup/gamend/releases/download/latest/gamend-rust-sdk.tar.gz) ·
[View the source](https://github.com/appsinacup/gamend/tree/main/clients/rust_template)

A crate for Bevy, Fyrox, macroquad and Rust tools, on stable Rust. Every
player-facing operation is a method, generated from the same OpenAPI document as
the other SDKs and named as the Godot SDK names it.

## Add it

From [crates.io](https://crates.io/crates/gamend):

```bash
cargo add gamend
```

Or unpack the download beside your project and use
`gamend = { path = "rust_sdk" }`. Every change to Gamend publishes both, at the
same version as the server it was built with (such as `1.1.1429`), so pick the
one your server runs or an older one: `cargo add gamend@=1.1.1429`.

The default `native` feature brings `ureq` and `tungstenite` with rustls. With
`default-features = false` the core has no threads and builds for wasm32: bring
your own `HttpTransport` and `WebSocketTransport`, and set `Config::clock`.

## Connect and sign in

```rust
use gamend::{events, json, models, Client, Config};

let client = Client::new(Config::native("https://game.example.com"));
let signed_in = client.auth().login_device("device-123");

// Once per frame:
client.poll();
if let Some(result) = signed_in.try_take() {
    if result.ok {
        client.realtime().connect();
    }
}
```

A call answers a `Ticket`, completed in `poll()`. Read it with `try_take()`, or
`.await` it, since it is a `Future`. `Client` is `Send + Sync`, so it can be a
Bevy `Resource`.

The session refreshes itself, and each refresh answers a new refresh token,
whose 30 days start again. `client.auth().session_changes()` drains every
sign-in, refresh and sign-out (`None`) since the last call: save the latest
where your platform keeps secrets and hand it to `client.auth().restore` on the
next run.

### Ways to sign in

`Auth` signs in with a device id (`login_device`), an email and password
(`login_email`), a Steam session ticket (`login_steam`), a Google ID token or an
Apple authorization code from the platform's native sign-in (`login_google`,
`login_apple`), and a provider's page (`sign_in("google")`, through
`Config::open_url`). `link` and `link_steam` add a provider to the signed-in
account instead. A guest (a device sign-in) that signs in with `login_email`,
`confirm_registration`, `login_with_code`, `reset_password`, `login_steam`,
`login_google`, `login_apple` or `sign_in` sends its session along, renewed first if it lapsed, so the server
merges what the guest did into the account ([guests](/docs/authentication#a-guest-who-signs-in)).

`register_email(email)` (`register_email_as(email, username)`) makes an account
and is not a sign-in: the server emails it a six-digit code, and
`confirm_registration(email, code, password)` sets its password and signs in
(`resend_confirmation(email)` sends a new code). The other emailed codes work
the same way, a request that always succeeds whether or not the address has an
account, then the code:

| Request | Then | Answers |
|---|---|---|
| `request_login_code(email)` | `login_with_code(email, code)` | a sign-in, with no password |
| `request_password_reset(email)` | `reset_password(email, code, password)` | the new password set, and a sign-in |
| `request_email_change(email, current_password)` | `confirm_email_change(code)` | the signed-in account's new address |

Each of these that answers a session keeps it as a login does, and
`session_changes()` reports it: `confirm_email_change` too, since the change
revokes the account's tokens and answers new ones. An empty `current_password`
sends none, for an account without one. A wrong code fails with `invalid_code`
(`wrong_code` for an email change), too many with `account_locked`. The same
operations on `client.api()` (`authentication_login_with_code`, ...) only make
the call and keep nothing.

## Calls and replies

```rust
let joined = client.api().lobbies_quick_join(json!({ "title": "duel", "max_users": 2 }));

// Later, after a poll:
if let Some(reply) = joined.try_take() {
    if let Some(lobby) = reply.as_model::<models::Lobby>() {
        client.realtime().join_lobby(&lobby.id);
    }
}
```

A method takes the path's parameters, then the body. Where every query key is
optional, `<name>_with` also takes them. A missing required field is not sent:
the reply's `error` names it. The admin API is left out, since a game never holds
an admin token.

Set `config.locale = "zh-CN".to_string()` before `Client::new` to have the
titles and descriptions of quests, leaderboards and tournaments come back in the
player's language: every call then sends it as `Accept-Language`
([how the server picks](/docs/localization#how-a-page-picks-its-locale)).
Unset, the header is not sent and the server answers in its default language.

## Realtime

Nothing calls back into your game. Each frame, read what arrived:

```rust
for event in client.drain_events() {
    if event.kind == events::LOBBY_UPDATED {
        refresh_lobby(&event.payload);
    }
}
```

A dropped connection reconnects, refreshes its token and rejoins its topics. The
`commands` module has a function for each event a channel answers. Live key-value
rows are `client.kv()`, merged profiles and online state `client.presence()`, each
with its own changes to drain.

## WebRTC

`client.webrtc()` runs the server's DataChannels over any `PeerTransport`. None
ships yet, so bring one that wraps your engine's WebRTC library.
