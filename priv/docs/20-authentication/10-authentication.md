---
icon: hero-finger-print-solid
---

# Authentication

The platform supports multiple authentication methods. All API authentication uses JWT tokens (access + refresh). Browser sessions use cookie-based session tokens.

## Supported methods

- **Email / Password** — registration in the browser with a confirmation email,
  or from a game client with `POST /api/v1/register`
- **Magic link** — passwordless login via email link
- **Device token** — anonymous / guest authentication via unique device IDs
- **OAuth** — Discord, Google, Apple, Facebook, GitHub, Steam

A provider goes live once its credentials are set (see its setup page in this
section); its sign-in buttons, `/auth/<provider>` routes, and the
`GET /api/v1/auth/providers` listing follow automatically. Set
`GAMEND_OAUTH_<PROVIDER>_ENABLED=false` to switch one off while keeping its
credentials.

An optional **captcha** (see below) protects the browser registration and
magic-link forms; it does not apply to any of the game-client flows.

## JWT token flow (Email / Password / Device)

A game client signs a player up in two steps, and the password comes second:

1. `POST /api/v1/register` (`email`, optional `username`) creates the account
   and queues the confirmation email, as the browser form does. It answers
   `201` with the account (`user_id`, `username`, `display_name`,
   `email_confirmed: false`) and no tokens, without waiting on the mail
   server. An address that already has an account gets the same answer, so
   nobody learns which addresses are registered; its owner is emailed a login
   link instead.
2. The email carries a link and a six-digit code. The game asks the player for
   the code and a password and sends them to `POST /api/v1/register/confirm`
   (`email`, `code`, `password`), which confirms the email, sets the password
   and answers a session, as login does. From then on `POST /api/v1/login`
   signs in with that password. A player who opens the link instead, on a
   computer say, confirms on the website; the code still works after, so
   the game waiting on it is not stuck: it sets the password and signs in
   as before. Once the account has a password (set in the website's
   settings), the right code answers `409 already_confirmed`, and the game
   logs in with the password instead.

Why the password waits: anyone can type any address. A password chosen at
registration would belong to whoever typed it, and once the address's owner
opened the confirmation email, the account they confirmed would let that
person in. The code proves the inbox, so the password set with it is the
owner's.

A wrong, spent or expired code and an address with no account waiting both
answer `401 invalid_code`. Wrong codes count toward the
address's lockout (below), shared with passwords; the
one that locks it answers `429 account_locked` and voids the code. A password
the server refuses is `422`, checked before the code so it costs no attempt:
shorter than `GAMEND_AUTH_MIN_PASSWORD_LENGTH` (8), longer than 72 characters, or,
with `GAMEND_AUTH_PASSWORD_ASCII_ONLY=true`, holding anything but printable
ASCII. A plugin adds rules of its own with the `validate_password/1` hook, which
answers `:ok` or `{:error, message}` (shown to the player). All of them apply
where a password is set, not at sign-in, so a password set before still works.
`POST /api/v1/register/resend` (`email`) emails a new code, and only the
newest works; it answers `{"ok": true}` whatever the address, and sends at
most one email per account a minute. Codes and links last
`GAMEND_AUTH_CONFIRM_EMAIL_DAYS`.

A password forgotten, in a game: `POST /api/v1/password/reset` (`email`)
emails six digits, and `POST /api/v1/password/reset/confirm` (`email`,
`code`, `password`) sets the new password and answers a session, as login
does. The first answers `{"ok": true}` whatever the address and sends at
most one email per account a minute; the second answers as
`register/confirm` does, but never `409`, and confirms an account that was
not. It shares the code, its lockout and its lifetime with confirmation.

Log in with an emailed code: `POST /api/v1/login/code` (`email`) emails six
digits, and `POST /api/v1/login/code/confirm` (`email`, `code`) signs in and
answers a session, as login does. It answers as the reset does. A confirmed
account keeps its password and sessions; one not yet confirmed is confirmed
by it, its password dropped and every earlier session ended, as the site's
magic link does. Any code the server emailed the address signs in: each
proves the same inbox. The website's log-in page asks for the same code
(**Email me a login code**), typed on the page; its email carries a magic link
beside the code.

An email changed, in a game, as the settings page changes it:
`POST /api/v1/me/email` (`email`, and `current_password` when the account
has one) emails the new address the page's link and six digits, and
`POST /api/v1/me/email/confirm` (`code`) takes the address. A guest adds its
first address the same way. The first answers `{"ok": true}` also for an
address another account has, which is sent nothing, and sends at most one
email a minute; a bad address or the account's own is `422`, and a missing or
wrong `current_password` `401 invalid_current_password`. The second
confirms the account, ends its tokens as any email change does, and answers
a new session; a wrong, spent or expired code is `422 wrong_code` (not a
`401`, which a client would answer by renewing), and wrong codes count
toward the new address's lockout (`429 account_locked`, the code void).
Either the link or the code changes the address, and the other stops
working. The Balaur SDK confirms with `client::confirm_email_change`, which
opens the new session.

A taken username is `409`; a taken email is not, as above. An address mail
cannot be sent to (`ana@gmail`, a trailing or doubled dot) is `422`, "must
look like name@example.com" (`Gamend.Accounts.EmailAddress`), at sign-up, an
email change and a provider's sign-in alike. A plugin that refuses the
sign-up is `403 registration_refused`. The first account on a server is the admin. The
browser form confirms it as it is created and signs it in, since a fresh
server may have no mail set up yet; from a game client it confirms with its
email like any other.
Deleting an account (`DELETE /api/v1/me`) sends `current_password` when the
account has one.

```text
  1. LOGIN
     Client ──► POST /api/v1/login         ──►   Verify credentials
                (email + password)                 │
                                                   ▼
            ◄── { access_token, refresh_token } ◄─ Guardian signs JWT

  2. AUTHENTICATED REQUEST
     Client ──► GET /api/v1/me              ──► Guardian verifies token
                Authorization: Bearer {token}      │
                                                   ▼
            ◄── { user data }                 ◄── Load user from claims

  3. TOKEN REFRESH
     Client ──► POST /api/v1/refresh         ──► Guardian exchanges token
                { refresh_token }                  │
                                                   ▼
            ◄── { access_token, refresh_token } ◄─ New access token
```

Access tokens are short-lived: 15 minutes by default, set with `GAMEND_AUTH_ACCESS_TOKEN_TTL_MINUTES`. Refresh tokens last 30 days by default, set with `GAMEND_AUTH_REFRESH_TOKEN_TTL_DAYS`. Every login and refresh answers `expires_in`, the access token's lifetime in seconds; schedule the refresh from it rather than from a fixed interval. A changed setting applies to tokens issued after it. Both are signed JWTs, but each authenticated request still loads the user from the database. So a token stops working once the account is deactivated or its tokens are revoked (logout, password or email change).

Refresh returns a new access token and a new refresh token, whose lifetime starts again: a client that renews keeps its player signed in for as long as it is used, as the website's remembered session does, and one left unused for the refresh token's lifetime signs in again. Keep the refresh token each refresh answers. The one it replaces works until its own expiry; logging out, a password or email change and `revoke_all_tokens/1` end both.

The website's `/play` page signs the game in to the reader's account: it makes an access and a refresh token and puts them in `localStorage` as `gamend_access_token` and `gamend_refresh_token`, where the Godot SDK finds them. They belong to that browser's sign-in. Logging out of the website removes both and ends the refresh token, also one the game renewed since; other devices stay signed in. The access token runs out within its 15 minutes. While signed in, whoever is at the browser can read them, as they could use the page.

Token responses wrap their fields in a `data` object (`{"data": {"access_token": "..."}}`); the diagrams leave that wrapper out.

### Unconfirmed email

Registering takes no password, so an unconfirmed account normally has none.
One can still hold one: a guest account given an email, or an account
registered before registration stopped taking a password. That password signs
nobody in until the email is confirmed: `POST /api/v1/login` answers
`403 email_not_confirmed`, and the browser form says to confirm first. Both
say so only after the right password, so a guesser learns nothing. Four things
confirm it:

| What | The password |
|---|---|
| The code in the confirmation email (`POST /api/v1/register/confirm`) | is the one sent with the code |
| The link in the confirmation email | is removed: set one in the account settings it opens |
| An emailed login link (magic link) | is removed, as for the confirmation link |
| Signing in with a provider that vouches for the address (a verified email) | is removed, as for a login link |

Each proves the player owns the inbox. None keeps a password set before that,
because whoever set it may not be the address's owner; the page a link opens
says so first, and only after its button does it confirm, so a mail scanner
that opens every link confirms nothing. The code, a login link and a provider
also revoke every session and token the account held, and all of them remove
its device id, which whoever registered the address may have put there. A
guest in a game who adds an address with `POST /api/v1/me/email` keeps its
device: the code is entered in the guest's own session. An admin can also mark
an email confirmed in **Admin → Users**.

## Approving a change by email

A stolen session or password is enough, by default, to add a new way to sign
in, and with it to keep the account. With
`GAMEND_AUTH_REQUIRE_EMAIL_VERIFICATION=true`, each change that adds one also
takes six digits emailed to the address the account has now:

| Change | API | Website |
|---|---|---|
| The email | `POST /api/v1/me/email` | Account settings |
| The password | `PATCH /api/v1/me/password` | Account settings |
| A provider linked | `POST /api/v1/me/providers/…`, all four routes | The **Link** buttons, checked when the provider sends the player back |
| A device linked | `POST /api/v1/me/device` | |
| A personal API token | | The **API tokens** tab |
| A provider removed | | The **Remove** buttons |
| The account deleted | | **Delete account** |

`POST /api/v1/me/email_code` emails the code (at most one a minute, answering
`{"ok": true}` either way), and the change carries it as `email_code`:

| Answer | Why |
|---|---|
| `403 email_code_required` | The change carried no code: ask for one, and send it again |
| `422 wrong_code` | Wrong, spent or expired. Not a `401`, which a client would answer by renewing |
| `429 account_locked` | Too many wrong codes: they count toward the address's lockout (below), and the one that locks it voids the code |
| `403 email_not_confirmed` | From `/me/email_code`: the account has no confirmed address to send to |

A code approves one change, and works for `GAMEND_AUTH_MAGIC_LINK_MINUTES`. It
is no sign-in code, and a sign-in code does not approve a change. A change
refused for another reason first (a password too short, a bad address) spends
none.

On the website, the change's button (**Save**, **Link**, **Delete account** and
so on) emails the code and opens a popup that asks for it. The change is made
once the right code is entered there. Closing the popup changes nothing.

Only an account with a confirmed address is asked. Where no code is asked for,
because the setting is off or the account has no such address, the website asks
for a recent sign-in for the same changes: one older than
`GAMEND_AUTH_SUDO_MODE_MINUTES` (below) goes to the sign-in page and back. A code
needs no recent sign-in beside it, since an emailed login link would prove the
same inbox. A guest is asked for neither, having no way to sign in again, and is
still one after typing an address they have not confirmed. The API asks for the code alone, so there a stolen token of an account
with no confirmed address is still enough. A server's own code is never asked: a plugin that calls
`Accounts.update_user_password/2` changes the password.

The server must be able to send email, and a game must know the answers above
before this is turned on: one whose SDK is older has its changes refused. The
SDKs ask for the code with `request_email_code` (Balaur:
`users::request_current_user_email_code`, Godot:
`user_request_current_user_email_code`).

## Browser sessions and emailed links

The website signs in with a session cookie rather than JWTs. The windows are settings on the `auth` group:

| Setting | Default | What it bounds |
|---|---|---|
| `GAMEND_AUTH_SESSION_DAYS` | `14` | A browser session and its remember-me cookie. An active session is renewed once it is half this old, so only an idle one runs out. |
| `GAMEND_AUTH_MAGIC_LINK_MINUTES` | `15` | An emailed login link, and the code that approves an account change (above). Capped at 60: whoever can read the email can sign in while it lives. |
| `GAMEND_AUTH_CONFIRM_EMAIL_DAYS` | `7` | The link and the code that confirm a new account's email. |
| `GAMEND_AUTH_CHANGE_EMAIL_DAYS` | `7` | The link and the code that confirm a changed email address. |
| `GAMEND_AUTH_SUDO_MODE_MINUTES` | `10` | How recently a user must have signed in to make one of the changes above on the website when it takes no emailed code, with ten minutes more to fill the form in. Also how recently an admin must have signed in to download the settings. |
| `GAMEND_AUTH_REQUIRE_EMAIL_VERIFICATION` | `false` | Whether a change to how an account signs in takes a code from its current address (above). |

### A guest who signs in

A guest (an account with no email and no provider, made for a visitor's first saved action) has two ways to an account. **Registering** turns the guest account itself into the real one, so everything stays. **Signing in to an account they already have** merges the guest's progress into that account before the guest account is deleted (`Gamend.Accounts.GuestMerge`). The account's own data is never overwritten or deleted:

| What | How it joins the account |
|---|---|
| The host's own data | The `merge_user_data/2` hook runs first and merges what the host understands, by its own rules |
| Other KV keys | Moved where the account has none; a key both have stays the account's |
| Wallets, inventory | Moved: taken off the guest and added to the account's in one transaction, so a coin the guest spends meanwhile is not also moved |
| Purchases and the entitlements they made | Moved (`Gamend.Payments.move_purchases/2`): a subscription goes on renewing for the account and is not cancelled with the guest. A key both hold keeps the row that lasts longer |
| Entitlements granted without a purchase | Added to the account, and the later end wins. One the account had revoked stays revoked |
| Leaderboard records | `best` boards keep the better score, `incr` boards add, `set` and `decr` only where the account has none |
| Quest progress | Moved for quest periods the account has not played |
| Tournament entries | Moved for tournaments the account has not entered, bracket and matches with them; beside the account's own entry the guest's is withdrawn or forfeited |
| Play results | Moved: the guest's plays join the account's history |
| Activity days, analytics events, content reports, notifications | Moved |
| `users.metadata`, `users.preferences` | Keys the account lacks |

Sessions, push tokens, bans and lobby or party seats are not moved. Before anything moves, the guest's credentials are revoked (its sessions deleted and `token_version` bumped, so its access and refresh tokens stop working) and its game sockets are disconnected: a client still signed in as the guest cannot keep spending what is being moved.

A game client's guest merges the same way. The API's sign-ins read the guest's access token the request carries (`Authorization: Bearer`, `GamendWeb.Auth.GuestCaller`) and merge that guest into the account they sign in to:

| Sign-in | The account |
|---|---|
| `POST /api/v1/login` | the email's |
| `POST /api/v1/register/confirm` | the one `POST /api/v1/register` made, which so gets all the guest did |
| `POST /api/v1/login/code/confirm`, `/api/v1/password/reset/confirm` | the email's |
| `GET /api/v1/auth/{provider}`, then its poll | the provider's, found or made; the guest is kept with the started session |
| `POST /api/v1/auth/{provider}/callback`, `/api/v1/auth/google/id_token`, `/api/v1/auth/apple/ios/callback` | the provider's, found or made |

A token of an account that is no guest, or one that is invalid, expired or revoked, is ignored there: the sign-in goes ahead with no merge, never a 401. A device login (`POST /api/v1/login/device`) is the guest's own and merges nothing. The Balaur SDK renews a token about to expire before each call, so a guest's is current when it signs in.

### Coming back after signing in

A reader who signs in comes back to the page they were on, by a password, an emailed link or a provider. When a sign-in page (`/users/log_in`, `/users/register`, under a locale prefix too) is opened, the `:browser` pipeline's `UserAuth.store_return_to/2` keeps where to come back to in the session as `:user_return_to`, which `log_in_user/3` redirects to:

1. its `?return_to=<path>`, when the link names one. A protected page's redirect does (`require_authenticated_user/2`, `require_registered_user/2`), since that request's `Referer` is the page before it;
2. else the page the link was on, from the `Referer` header (this site's host only). No page needs to pass anything.

Only a path on this site counts (`UserAuth.safe_return_to/1`: one leading `/`, no host, no scheme, not a sign-in page). With neither, the session keeps what it had, so a failed password, which reloads the page, keeps it too. A guest who registers is still signed in to the same account, so the registration page sends them straight back. The sign-in pages are always loaded by a request, never over the socket (`GamendWeb.LiveNav` lists them as controller pages), so the `Referer` is always sent. A browser that strips it lands on the default page. Grants carry idempotency keys and the other steps only move what the account lacks, so a retried sign-in adds nothing twice.

## Failed password lockout

The per-IP auth rate limit caps how fast one machine can guess, not guesses spread across many machines at one account. It counts only guesses: a right password gives its request back, so many players behind one address can sign in at once. So failed passwords are also counted per email address: `GAMEND_AUTH_LOCKOUT_ATTEMPTS` failures (default `10`, `0` turns it off) within `GAMEND_AUTH_LOCKOUT_WINDOW_MINUTES` (default `15`) lock password sign-in for that address for `GAMEND_AUTH_LOCKOUT_MINUTES` (default `15`). The count lives in the database, so it holds across instances, and a correct password clears it.

While locked, the password is not checked at all: `POST /api/v1/login` answers `429 account_locked` with a `Retry-After` header, and the browser form says to try again later. An address with no account counts and locks exactly like one with an account, so the lock never reveals which addresses are registered.

A wrong emailed code counts as a failure too (`POST /api/v1/register/confirm`, `/password/reset/confirm`, `/login/code/confirm`; an email change's code, `POST /api/v1/me/email/confirm`, toward the new address; the code that approves an account change, toward the current one), and a locked address refuses codes as it refuses passwords. The failure that locks it also voids the account's code, so each new email gives a guesser only a few tries at six digits. With the lockout off, codes are left to the per-IP rate limit alone, except the one that approves an account change, which a single wrong try voids.

Only password sign-in and codes are locked. An emailed login link, the confirmation link and provider sign-ins still work, so someone failing at a player's password cannot shut the player out. An admin can lift a lock from the user's page in **Admin → Users**.

## Deleting an account

`DELETE /api/v1/me` and **Delete account** on the settings page delete the account at once by default. With `GAMEND_AUTH_DELETION_GRACE_DAYS` set, they schedule it that many days out instead, and sign the account out everywhere (sessions, access, refresh and personal API tokens). Until the date:

- **API sign-ins are refused** with `403 deletion_scheduled`: password, device and provider logins alike. A game client may sign in on its own, from a stored device id or a silent provider login, and that must not undo a deletion the player asked for.
- **Signing in on the website keeps the account**, with a message saying so. A person is at the keyboard there.
- **An admin can keep it** from the user's page in **Admin → Users**, where a scheduled account is marked **Deleting**.

On the date, the retention sweep deletes the account with `Gamend.Accounts.delete_user/2`, so every cleanup and the `after_user_deleted` hook run as for an immediate deletion. Admin deletions and the retention sweeps of inactive accounts never wait.

Whoever asked, what the account still has open closes within a second of the delete (`GamendWeb.AccountKicks`): its game sockets, which are refused when they reconnect, and its pages on every tab and device, which come back signed out.

The settings page asks why, before **Delete account**: a list of common reasons (`Gamend.Accounts.DeletionReason`), optional and never free text. **Admin → Analytics → Accounts** counts what was said and who deleted, with no account attached:

- `accounts.deletion_requested`, split by `reason`, once per request: a scheduled deletion the player cancels still counts. `DELETE /api/v1/me` takes the same optional `reason`, one of the list's keys (`not_using`, `not_for_me`, `other_app`, `problems`, `privacy`, `other`); any other value is `422 validation_failed` and deletes nothing.
- `accounts.deleted`, split by `by` (`Gamend.Accounts.DeletedBy`): `self`, `admin`, `guest_merge`, `orphan` (a provider-only account removed while linking its provider) and the retention sweeps, `anonymous`, `unconfirmed` and `inactive`.

## OAuth: browser redirect (polling)

For game clients that can't handle OAuth natively. The client opens a browser, then polls for the result.

```text
  Client ──► GET /api/v1/auth/{provider}
         ◄── { session_id, authorization_url }

  Client ──► Opens authorization_url in browser
             Browser ──► OAuth Provider ──► User authenticates
             Provider ──► Callback to server
             Server stores result in DB

  Client ──► GET /api/v1/auth/session/{session_id}   (poll)
         ◄── { status: "pending", session: null }    (repeat)
         ◄── { status: "completed", session: { access_token, refresh_token, ... } }
```

`session` is the same `Session` email login answers, served once: later polls
say `completed` with `session: null`. A sign-in the server refuses ends as
`status: "error"` with a code in `error` (`account_not_activated`,
`deletion_scheduled`, `sign_in_failed`, `authentication_failed`) and prose in
`message`.

## OAuth: direct code exchange

For clients that handle OAuth natively (mobile SDKs, Steam auth tickets). No browser or polling needed.

```text
  Client ──► Initiates OAuth via native SDK
  Provider ──► Returns authorization code to client

  Client ──► POST /api/v1/auth/{provider}/callback  { code: "..." }
         ◄── { access_token, refresh_token, user_id, username, display_name }
```

Native Google (`POST /api/v1/auth/google/id_token`, `{id_token}`) and native
Apple (`POST /api/v1/auth/apple/ios/callback`, `{code}`) answer the same. For
Steam, `code` is the hex ticket from `ISteamUser::GetAuthTicketForWebApi`.

Every one of these signs in, finding or creating the account. A bearer token
on the request changes nothing; linking is its own endpoint.

## Usernames

Usernames and display names are UTF-8 (`utf8`) Unicode, in any language.
Every account has a unique `username` handle: chosen at sign-up (`username` on
`POST /api/v1/register`) or generated from the display name, and changed with
`PATCH /api/v1/me/username`. It is 3-32 letters or digits of any language (by
default: `GAMEND_LIMITS_MIN_USERNAME`, `GAMEND_LIMITS_MAX_USERNAME`),
joined by single `.` `_` `-` separators. It is stored NFKC-normalized
([UAX #15](https://www.unicode.org/reports/tr15/)) and lowercased, so `Wang`,
`ＷＡＮＧ` and `wang` are one name.

Against impersonation it applies the two rules of Unicode's security standard
that browsers apply to international domain names, and nothing more:

| Rule | Allowed | Refused | Source |
| --- | --- | --- | --- |
| One script, or Latin with Chinese, Japanese or Korean | `дмитрий`, `王wang`, `小明abc`, `yamada太郎`, `김민준kim` | `pаypal` (Cyrillic `а`), `ivanиван` | [UTS #39](https://www.unicode.org/reports/tr39/#Restriction_Level_Detection) section 5.2, "Highly Restrictive" |
| Accents never repeated, at most four stacked | `nguyễn`, `tiệp` | `café` with the accent typed twice | [UTS #39](https://www.unicode.org/reports/tr39/#Optional_Detection) section 5.4 |

Latin, Cyrillic and Greek share dozens of identical letters, so mixing them
lets one handle pass for another; Chinese, Japanese and Korean share none
with Latin, so mixing those is safe. A CJK character that resembles a Latin
letter or separator (`丨`, `一`) is no more confusable than `1` and `-`, which
any ASCII handle holds, so `tom一号` is fine.

A refused handle answers `422 validation_failed` with the rule it broke in
`errors.username`; one another account already has is `409 validation_failed`,
at sign-up and on `PATCH /api/v1/me/username` alike. Display names have none of these rules. Both go through the
chat word filter: a username or display name with a `block` or `mask` word is
refused, and one a provider or device brings is dropped at login
([Chat](/docs/chat#names)).

A plugin replaces these rules with the `validate_username/1` hook, to keep
handles to ASCII say, as GitHub and Discord do: it
receives the normalized handle and answers `:ok`, `{:error, message}` (shown
to the player) or `:default` for core's rules. Core keeps only length,
uniqueness, the absence of invisible characters and the word filter, which no
plugin can lift. For a policy on top of
core's — reserved names, say — `before_user_update` refuses a
player's change with its own message (the settings page shows it; over the
API a username refused with a string or an atom is `422` with it in
`errors.username`, any other veto `403 rejected`) and `before_user_register` swaps the
generated handle at sign-up; a sign-up always ends with a valid handle, so a
plugin bug never locks a player out. Details in the
[server scripting guide](/docs/server-scripting).

## Provider linking

A signed-in player can add providers to their account, and unlink them later.
The user table stores provider IDs as nullable fields (discord_id, google_id,
apple_id, facebook_id, github_id, steam_id, device_id). Linking mirrors signing in, under
`/api/v1/me` and with the player's bearer token:

| Sign in (`/api/v1/auth`) | Link (`/api/v1/me/providers`) |
| --- | --- |
| `POST /{provider}/callback` `{code}` | `POST /{provider}` `{code}` |
| `POST /google/id_token` `{id_token}` | `POST /google/id_token` `{id_token}` |
| `POST /apple/ios/callback` `{code}` | `POST /apple/ios` `{code}` |
| `GET /{provider}`, then poll `GET /session/{id}` | `POST /{provider}/authorize`, then poll `GET /sessions/{id}` |

A link answers the whole current user, whose `linked_providers` shows the new
one, and pushes `updated` on the user channel. A provider account that
already belongs to another player is `409 provider_already_linked`; a polled
link ends with that code in `error`. `DELETE /api/v1/me/providers/{provider}`
unlinks, refusing the last provider (`last_auth_method`); `POST` and
`DELETE /api/v1/me/device` do the same for the device id.

An account whose email is not confirmed links nothing
(`403 email_not_confirmed`), unless the provider vouches for that same
address: its owner may yet claim the account, and a link made before would
still open it. A provider's email is stored only when the provider says it is
verified. Facebook never does, so an account made with Facebook has no email
until the player adds one. A link can also take an emailed code
([Approving a change by email](#approving-a-change-by-email)).

## Captcha

Optional human verification on the browser sign-up forms, using
[Cloudflare Turnstile](https://developers.cloudflare.com/turnstile/). Off by
default.

It guards the two paths that send an email to an address the submitter chose:
**registration** and the **login code**. Those are the spam-relay vector: an
attacker who cannot read the inbox can still make the server mail anyone, at
your domain's reputation.

Password login is deliberately **not** guarded. A captcha on every routine
sign-in is friction for returning players, and the credentials are their own
proof. Both forms already carry a per-IP rate limit; the captcha adds cover
against distributed abuse, where a botnet stays under the per-IP limit by
spreading itself across thousands of addresses.

**Game clients are unaffected by default.** The captcha guards the browser
forms only; `POST /api/v1/register` and device login take none, so turning it
on cannot break a shipped Godot or JS client. The API sign-up has the auth rate
limit. To guard it too, set `GAMEND_CAPTCHA_API_REGISTER=true`: the client
then sends a Turnstile token as `captcha_token` (from a web export or a
webview), and is answered `403 captcha_required` / `captcha_invalid` without
one. A client that cannot render the widget can then no longer register.

For a public server that takes email sign-ups from game clients, turn it on
if your clients can show the widget. The per-IP limit is 10 sign-ups a
minute, and IPv6 clients count per /64 network, but a botnet brings its own
addresses. Every sign-up it makes queues an email to an address it chose,
and bounces from made-up addresses cost your domain its reputation. Clients
that cannot show the widget can sign players in with device login, which
sends no email, and add an email later.

### Setup

Create a widget at
[dash.cloudflare.com](https://dash.cloudflare.com/?to=/:account/turnstile)
(free, no request cap, no card) and set:

```bash
GAMEND_CAPTCHA_ENABLED=true
GAMEND_CAPTCHA_SITE_KEY=0x4AAA...
GAMEND_CAPTCHA_SECRET_KEY=0x4AAA...
```

Development and test need none of it: with the keys unset the server falls back
to Cloudflare's published dummy pair, which passes on any host including
localhost. That keeps the widget on the page in development, so a form that only
breaks with a captcha in front of it breaks on your machine rather than in
production. To exercise the failure path, set `GAMEND_CAPTCHA_SECRET_KEY` to the
always-fails dummy `2x0000000000000000000000000000000AA`.

### Behaviour

- **Verification fails closed.** If Cloudflare cannot be reached, the submission
  is rejected rather than allowed through. Treating an unreachable verifier as a
  pass would let anyone able to sit between the server and Cloudflare switch the
  protection off, which is exactly the attacker.
- **Tokens are single-use** and expire after five minutes. A rejected submission
  resets the widget automatically, so the player can retry without reloading.
- **The Content-Security-Policy widens only while the captcha is enabled**, and
  only by naming `challenges.cloudflare.com` in `script-src` and `frame-src`. A
  deployment that never turns it on keeps the strict policy untouched.

Self-hosting behind a proxy that blocks Cloudflare, or deploying somewhere
Turnstile is unreachable, means leaving this off and relying on the rate limits.

## Reference

- **HTTP API:** [/api/docs](/api/docs) - every endpoint, parameter and response, generated from the spec.
- **Elixir API:** [`Gamend.Accounts`](https://docs.gamend.org/Gamend.Accounts.html) - the functions a plugin calls, with their
  signatures and docs.
