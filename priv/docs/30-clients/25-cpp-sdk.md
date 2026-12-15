---
icon: hero-cpu-chip-solid
---

# C++ Client SDK

[Download](https://github.com/appsinacup/gamend/releases/download/latest/gamend-cpp-sdk.tar.gz) |
[View the source](https://github.com/appsinacup/gamend/tree/main/clients/cpp_template)

A C++17 client for custom engines, Steamworks games and native tools, and the
core the [Unreal plugin](/docs/unreal-sdk) wraps. Every REST operation is a method, generated
from the same OpenAPI document as the other SDKs and named as the
[Godot SDK](/docs/godot-sdk) names it, so a game ported between engines calls
the same thing. It covers sign-in, the realtime connection and server hooks,
live key-value rows, presence, protobuf events and WebRTC, and it builds
without exceptions and without RTTI.

## Add it

Every change to Gamend puts the SDK on the `latest` release as
`gamend-cpp-sdk.tar.gz`. Fetch it from CMake:

```cmake
include(FetchContent)
FetchContent_Declare(gamend
  URL https://github.com/appsinacup/gamend/releases/download/latest/gamend-cpp-sdk.tar.gz)
FetchContent_MakeAvailable(gamend)

target_link_libraries(my_game PRIVATE gamend::gamend)
```

`latest` moves with each change. To stay on one version, unpack the tarball
into your tree and `add_subdirectory(cpp_sdk)`, or build it once and
`cmake --install` it, then `find_package(gamend 1 CONFIG REQUIRED)`. The
install carries the libraries it fetched, so those are found too.
`GAMEND_VERSION` in `gamend/version.hpp` names the release.

It brings [nlohmann/json](https://github.com/nlohmann/json), and libcurl and
[IXWebSocket](https://github.com/machinezone/IXWebSocket) for the transports it
ships, each from your build when it already has them. IXWebSocket has no
Schannel backend, so on Windows `wss://` goes through OpenSSL when the build
has one and through an [mbedTLS](https://github.com/Mbed-TLS/mbedtls) built
alongside the SDK when it does not. WebRTC is opt-in
(`GAMEND_WITH_WEBRTC=ON`, through
[libdatachannel](https://github.com/paullouisageneau/libdatachannel)). An
engine with its own HTTP, WebSocket or WebRTC stack turns those off and
implements the matching interface instead.

## Connect and sign in

```cpp
#include <gamend/gamend.hpp>

gamend::Config config;
config.base_url = "https://game.example.com";
config.http = gamend::make_curl_transport();
config.websocket = gamend::make_ix_websocket_transport();
gamend::Client client(std::move(config));

client.auth().login_device(device_id(), [&](const gamend::AuthResult& r) {
  if (!r.ok) return show_error(r.error);
  client.realtime().connect();
});

// Once per frame, on the game thread:
client.poll();
```

Callbacks run inside `poll()`, on the thread that calls it, never on a
network thread. That is where your game can touch its own state safely.

Besides a device id, `Auth` signs in with an email and password
(`login_email`), a Steam session ticket (`login_steam`), a Google ID token or
an Apple authorization code from the platform's native sign-in
(`login_google(id_token)`, `login_apple(code)`), and any configured provider
(`sign_in("google")`), which opens the provider's page through
`config.open_url` and waits for the player to finish. Signing in never links:
`link("google")` and `link_steam(ticket)` add a provider to the signed-in
account. A guest (a device sign-in) that signs in with `login_email`,
`confirm_registration`, `login_with_code`, `reset_password`, `login_steam`,
`login_google`, `login_apple` or `sign_in` sends its session along, renewed first if it lapsed, so the server
merges what the guest did into the account ([guests](/docs/authentication#a-guest-who-signs-in));
the server ignores any other account's token there.

`register_email` makes an account and is not a sign-in: it takes no password,
its callback gets the new account (`models::Registration`), and the session
does not change. The server emails a link and a six-digit code. The game asks
for the code and a password and calls `confirm_registration(email, code,
password)`, which signs in; `resend_confirmation(email)` sends a new code. A
player who opens the link instead sets the password on the website.

The other emailed codes work the same way: a request that always succeeds,
whether or not the address has an account, then the six digits.

| Request | Then | Answers |
|---|---|---|
| `request_login_code(email)` | `login_with_code(email, code)` | a sign-in, with no password |
| `request_password_reset(email)` | `reset_password(email, code, password)` | the new password set, and a sign-in |
| `request_email_change(email, current_password)` | `confirm_email_change(code)` | the signed-in account's new address |

Every call that answers a session keeps it as a login does: it becomes the
session the calls send, the refresh is scheduled, the socket follows, and
`on_session_changed` hears it. That includes `confirm_email_change`: the change
revokes the account's tokens, so its answer is a new session. A wrong code is
`invalid_code` (`wrong_code` for an email change), and too many wrong ones
`account_locked`. The same operations on `api()` (`authentication_login_with_code`,
...) only make the call: what they answer is not kept.

### Private CA bundles

For a self-hosted server using a private CA, give both transport factories
the trusted CA certificates as a `gamend::CaBundle`: the PEM text itself, or
the path to a PEM file.

```cpp
// The certificates the game already holds: an embedded resource, an Android
// asset, a file read through the engine's own file system.
const auto ca = gamend::CaBundle::pem(root_ca_pem);
config.http = gamend::make_curl_transport(ca);
config.websocket = gamend::make_ix_websocket_transport(ca);
```

`gamend::CaBundle::file("/path/to/rootCA.pem")` reads a file instead; a plain
string path, `make_curl_transport("/path/to/rootCA.pem")`, still works. PEM
text is one or more `-----BEGIN CERTIFICATE-----` blocks, and the transports
copy it. Text with none fails every request and connection with
`ca.problem()`'s message rather than falling back to the default trust.
PEM text over HTTP needs libcurl 7.77 or later; the libcurl the SDK fetches
when none is installed (Schannel on Windows) takes it.

Set these before moving `config` into the client. A file must stay available
for requests and reconnects. Both transports still verify the server
certificate and hostname. With no bundle, HTTP uses libcurl's default trust
configuration and WebSocket uses IXWebSocket's system trust configuration.

On macOS, the SDK builds IXWebSocket with Network.framework by default
when targeting macOS 10.15 or later. For a build that previously selected
Secure Transport, reconfigure with `-DUSE_NETWORK_FRAMEWORK=ON`. If you
supply your own IXWebSocket build, use a backend that supports CA bundles,
such as Network.framework, OpenSSL or mbedTLS.

## Calls and replies

Each method takes the path's parameters, then the request body, then the
query, then the callback. Replies read as typed models:

```cpp
client.api().lobbies_list_lobbies({{"title", "duel"}, {"page_size", 10}},
  [](const gamend::Response& r) {
    if (!r.ok()) return log(r.error);                   // "not_found", ...
    if (auto page = r.page<gamend::models::Lobby>()) {
      for (const auto& lobby : page->data) show(lobby.title, lobby.max_users);
      log(page->meta.total_count);
    }
  });
```

`gamend/models.hpp` has a struct for every schema the API answers with. The
untyped `data()`, `meta()`, `code()`, `message()` and `errors()` read the four
[response shapes](/docs/api-conventions) too. A required field left out is not
sent: the callback gets an error naming it.

Set `config.locale = "zh-CN"` before making the client to have the titles and
descriptions of quests, leaderboards and tournaments come back in the player's
language: every call then sends it as `Accept-Language`
([how the server picks](/docs/localization#how-a-page-picks-its-locale)).
Unset, the header is not sent and the server answers in its default language.

## Sessions

The access token lasts 15 minutes and the refresh token 30 days, unless the
server sets otherwise. The SDK reads the access token's lifetime from
`expires_in` and refreshes it before it lapses, and once more if a call answers
`401`. Each refresh answers a new refresh token, whose 30 days start again; the
SDK keeps it and calls `on_session_changed` with the new session. To stay
signed in across runs, keep what `on_session_changed` hands you each time and
give it back to `restore`:

```cpp
client.auth().on_session_changed([](const std::optional<gamend::Session>& s) {
  if (s) save_secret("gamend", gamend::dump(s->to_json()));
});

if (auto kept = gamend::Session::from_json(gamend::parse(load_secret("gamend")))) {
  client.auth().restore(*kept);
}
```

To switch between several kept accounts, check the one the player picked first
with `refresh_session`. It leaves the session in hand and the socket alone.
`restore` does not call `on_session_changed`, so save the fresh session too:

```cpp
client.auth().refresh_session(picked, [&](const gamend::AuthResult& r) {
  if (r.ok) {
    save_secret("gamend", gamend::dump(r.session.to_json()));
    client.auth().restore(r.session);
  } else if (r.response.status == 401 || r.error == "missing_refresh_token") {
    ask_to_sign_in_again();
  } else {
    show_try_again();  // no answer, or one that says nothing about the session
  }
});
```

## Realtime

`connect()` joins the player's `user:<id>` channel. Join others by topic and
listen to everything that arrives:

```cpp
client.realtime().join_lobby(lobby_id);
client.realtime().on_event([](const gamend::Event& e) {
  if (e.kind == gamend::events::LOBBY_MEMBER_JOINED) greet(e.payload);
});
client.realtime().call_hook("arena", "start", gamend::json::array(),
  [](const gamend::HookResult& r) { if (r.ok) begin(r.data); });
```

`Event::kind` names the event as `gamend::events` does (see
[realtime](/docs/realtime)). A dropped connection reconnects with backoff,
with a fresh token if the old one would not do, and rejoins every topic it
had; `on_state` reports each step. Set
`config.realtime_format = gamend::RealtimeFormat::Protobuf` for binary frames:
they are decoded before they reach you, with timestamps as unix milliseconds.
Metadata and KV data your plugin sends in its own schema reach a decoder you
register (`register_metadata_decoder`, `register_kv_decoder`).

`gamend::commands` has a function for each event a channel answers, such as
`commands::results_list(client.realtime(), {{"kind", "match"}}, done)`.

## Live rows and presence

```cpp
client.kv().subscribe({"progress", user_id});
client.kv().on_change([](const gamend::KvKey& key, const gamend::KvRow& row) {
  if (key.key == "progress" && row.exists) show(row.data);
});
```

A subscription survives reconnects, and `kv().row(key)` is the latest value
from any source. `presence()` keeps merged player profiles, lobbies and who is
online, filled from the realtime events.

## WebRTC

With `config.webrtc = gamend::make_libdatachannel_transport()`,
`webrtc().connect()` opens a DataChannel to the server, signaled over the user
channel, and `webrtc().call_hook` calls hooks over it at lower latency than
the socket (see [WebRTC](/docs/webrtc)).

## Tests

The SDK ships fake transports and a fake clock
(`gamend/testing/fake_transport.hpp`), so your own tests can answer requests,
play the server's frames and move time by hand. `gamend_conformance <url>` runs
the scenario every Gamend SDK passes against a running server: sign-in,
refresh, the socket, a lobby, hooks, KV, a dropped connection, and WebRTC
when built with it. CI runs it on every change, in JSON and protobuf.
