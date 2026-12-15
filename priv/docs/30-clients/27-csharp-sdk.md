---
icon: hero-code-bracket-square-solid
---

# C# Client SDK

[NuGet](https://www.nuget.org/packages/Gamend) ·
[Download](https://github.com/appsinacup/gamend/releases/download/latest/gamend-csharp-sdk.tar.gz) ·
[View the source](https://github.com/appsinacup/gamend/tree/main/clients/csharp_template)

A `netstandard2.1` client for .NET games and tools (MonoGame, Stride, Godot
.NET), and the core of the [Unity package](/docs/unity-sdk). Every player-facing operation is
a method, generated from the same OpenAPI document as the other SDKs and named
as the Godot SDK names it, in PascalCase. It starts no threads and uses no
reflection.

## Add it

From [NuGet](https://www.nuget.org/packages/Gamend):

```bash
dotnet add package Gamend
```

Or unpack the download and reference `src/Gamend/Gamend.csproj`. The one
dependency is [Newtonsoft.Json](https://www.newtonsoft.com/json). Every change to
Gamend publishes both, at the same version as the server it was built with
(`GamendVersion.Value`, such as `1.1.1429`), so pick the one your server runs or
an older one.

## Connect and sign in

```csharp
using Gamend;
using Gamend.Net;
using Newtonsoft.Json.Linq;
using Models = Gamend.Models;

var client = new Client(new Config
{
    BaseUrl = "https://game.example.com",
    Http = new HttpClientTransport(),
    WebSocket = new ClientWebSocketTransport(),
});

var signedIn = await client.Auth.LoginDevice(deviceId);
if (!signedIn.Ok) { ShowError(signedIn.Error); return; }
client.Realtime.Connect();
```

Call `client.Poll()` once per frame on the game thread. Every task completes
there, so an `await` continues on that thread and can touch game state. Do not
add `ConfigureAwait(false)`, which sends the continuation elsewhere.

The session refreshes itself, and each refresh answers a new refresh token,
whose 30 days start again. Save the session `client.Auth.OnSessionChanged`
hands you, each time, where your platform keeps secrets, and hand it to
`client.Auth.Restore` on the next run.

### Ways to sign in

`Auth` signs in with a device id (`LoginDevice`), an email and password
(`LoginEmail`), a Steam session ticket (`LoginSteam`), a Google ID token or an
Apple authorization code from the platform's native sign-in (`LoginGoogle`,
`LoginApple`), and a provider's page (`SignIn("google")`, through
`Config.OpenUrl`). `Link` and `LinkSteam` add a provider to the signed-in
account instead. A guest (a device sign-in) that signs in with `LoginEmail`,
`ConfirmRegistration`, `LoginWithCode`, `ResetPassword`, `LoginSteam`,
`LoginGoogle`, `LoginApple` or `SignIn` sends its session along, renewed first if it lapsed, so the server merges what
the guest did into the account ([guests](/docs/authentication#a-guest-who-signs-in)).

`RegisterEmail(email)` makes an account and is not a sign-in: the server
emails it a six-digit code, and `ConfirmRegistration(email, code, password)`
sets its password and signs in (`ResendConfirmation(email)` sends a new code).
The other emailed codes work the same way, a request that always succeeds
whether or not the address has an account, then the code:

| Request | Then | Answers |
|---|---|---|
| `RequestLoginCode(email)` | `LoginWithCode(email, code)` | a sign-in, with no password |
| `RequestPasswordReset(email)` | `ResetPassword(email, code, password)` | the new password set, and a sign-in |
| `RequestEmailChange(email, currentPassword)` | `ConfirmEmailChange(code)` | the signed-in account's new address |

Each of these that answers a session keeps it as a login does, and
`OnSessionChanged` hears it: `ConfirmEmailChange` too, since the change revokes
the account's tokens and answers new ones. A wrong code fails with
`invalid_code` (`wrong_code` for an email change), too many with
`account_locked`. The same operations on `client.Api`
(`AuthenticationLoginWithCode`, ...) only make the call and keep nothing.

## Calls and replies

```csharp
var reply = await client.Api.LobbiesQuickJoin(new JObject { ["title"] = "duel", ["max_users"] = 2 });
var lobby = reply.As<Models.Lobby>();

var page = await client.Api.LobbiesListLobbies();
foreach (var row in page.Page<Models.Lobby>().Data) Show(row.Title);
```

A method takes the path's parameters, then `body`, then `options` for the query.
A missing required field is not sent: the reply's `Error` names it. The admin API
is left out, since a game never holds an admin token.

Set `Locale = "zh-CN"` in the `Config` to have the titles and descriptions of
quests, leaderboards and tournaments come back in the player's language: every
call then sends it as `Accept-Language`
([how the server picks](/docs/localization#how-a-page-picks-its-locale)).
Unset, the header is not sent and the server answers in its default language.

## Realtime

```csharp
client.Realtime.OnEvent(e =>
{
    if (e.Kind == Events.LobbyUpdated) Refresh(e.Payload);
});
await client.Realtime.JoinLobby(lobby.Id);
var hook = await client.Realtime.CallHook("arena", "start", new JArray());
```

A dropped connection reconnects, refreshes its token and rejoins its topics.
`Commands` has a method for each event a channel answers, such as
`Commands.ResultsList(client.Realtime, parameters)`. Set
`RealtimeFormat = RealtimeFormat.Protobuf` for binary frames. Live key-value rows
are `client.Kv`, merged profiles and online state `client.Presence`.

## WebRTC

`client.WebRtc` runs the server's DataChannels over any `IPeerTransport`. None
ships yet, so bring one that wraps your engine's WebRTC library.
