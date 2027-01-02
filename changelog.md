# January 2027

- [added] A player's row on `/leaderboards` opens their window: Add friend, Report and Block, which says what it does first. A player you blocked is a row with no name and no picture, for you alone, and Unblock on it. A client reads the same: `blocked` on each leaderboard record, and `friendship` on a user it looks up (none, sent, friend, blocked). **Hosts:** the window is `GamendWeb.PlayerWindow`, for any page of yours where players meet.
- [added] A game can give its groups roles between admin and member, a vice leader for one, each with its own permissions: edit, invite, answer join requests, kick, mute, manage roles, delete. Members get them on the group's page, from a client or in Admin → Groups. **Hosts:** declare them with `group_roles/0`; with none, groups work as before.
- [added] **Hosts:** a page-meta provider adds its own `<meta>` tags to a page, an App Store banner for one: `meta/1`.
- [fixed] The Balaur SDK's log names a row it could not read by its kind alone, never by a code in its key.
- [fixed] The "Are you sure?" dialog and the report pages show in the player's language.
- [fixed] The C++ SDK builds on a Mac with an Xcode older than 26.
- [fixed] An App Store or Google Play purchase is granted even with a website checkout left open, which is closed so nobody pays twice. A test purchase refused before its account was named is granted when it is validated again.

# December 2026

- [added] A product can be bought again and again, each purchase its own and refunded alone (`per_subject: "purchase"`), also through the App Store and Google Play.
- [added] Every SDK signs in with emailed codes, password resets, email changes, Google and Apple, and a guest's progress joins the account. A host can limit new passwords to ASCII characters, and a plugin can add its own password rules.
- [added] A game can keep recent opponents apart in matchmaking and leave the rest to the built-in matcher; the guide has a ready recipe.
- [added] A plugin can refuse or change more: wallet and item changes, scores, key-value writes, friend requests and bans. It hears of a block and of leaving a group or party first, and records a match before its players can queue again. **Hosts:** granting, spending, scoring, banning, lifting a ban and deleting a key can now answer `{:error, {:hook_rejected, reason}}`.
- [added] One time zone for the whole server: quest resets, schedules and tournaments follow it.
- [added] Names go through the chat word filter, with a game's own word lists. A host can offer its own avatar pictures.
- [added] Lobbies, parties, ready checks and tickets can be replaced in one step. Many key-value rows at once, typed Balaur replies and private CAs in the C++ SDK.
- [added] Every SDK can ask for replies in the player's language: `locale` in C++, C#, Rust, Unity, Unreal and JavaScript, `set_locale` in Godot.
- [added] A game with several saved accounts can check one before switching to it: `refresh_session` in the C++ and Rust SDKs, `RefreshSession` in C# and Unity.
- [added] A client has the wallet, the unread notifications, its quests and the server's clock from its socket: rows to subscribe to and the join's reply, with no calls at launch. The Balaur SDK keeps a row's pushed value and subscribes again to a lobby member's row after a reconnect, and says each row that changed or was deleted while the connection was down.
- [added] A player can turn friend requests off, on the Friends tab or from a client: nobody can send them a new one.
- [added] A client looks a player up by exact username and a group by its address, and reads its own join requests, its purchases and a link to Stripe's billing portal. User search puts an exact match first.
- [added] A player can be reported for what they did outside chat: the `player` report kind, with Warn, Mute and Ban in Admin → Reports. The chat report queue can ban too, and two moderators closing one chat report no longer both message the player. **Hosts:** such a report closes as `actioned` or `dismissed`, two new statuses, never `fixed`.
- [added] A client watches a tournament, a leaderboard or the quest catalogue live, entered or not: the `tournament:<id>`, `leaderboard:<id>` and `quests` channels, with a join helper in every SDK.
- [added] More arrives live: a chat read on another device, a declined group invite, join requests to a group's admins, and a group's deletion. **Hosts:** on the `"groups"` PubSub topic, `:group_updated` and `:group_deleted` now say whether the group was hidden, as a third element.
- [added] One connection per account: a new socket can replace the account's oldest instead of being refused (`GAMEND_REALTIME_SOCKET_LIMIT_POLICY=replace`). **Hosts:** ship the updated SDK before turning it on.
- [added] A plugin can check an avatar before it is set, and refuse it, as it can a name. **Hosts:** `before_user_update` now also runs for avatars, with `"profile_url"`; a hook that refuses what it does not know refuses those too.
- [added] A host can call a hooks function as a given player: `Gamend.Hooks.with_caller/2`.
- [added] A client can send a write again safely: with an `Idempotency-Key` header, or `idempotency_key` on a hook call over the socket or WebRTC, the server runs it once and answers a repeat with the first reply, except a 429, which may be sent again with the same key. Every SDK can send one. **Hosts:** run the migration.
- [added] A plugin can add settings to a play's result after it started, while it runs: `Gamend.Results.update_metadata/2`. Clients get the change as `result_updated`.
- [added] A guide and an example plugin for turn-based matches: hidden moves, a clock on each round, reconnects, and a match that goes on when a server restarts.
- [added] A container a host runs can use the machine's devices, a graphics card included: `:devices` in `Gamend.Containers.create/1`.
- [added] The log-in page emails a login code, typed on the page, with the magic link in the same email. One email field and one password, and the buttons two a line. **Hosts:** translate the new words of `UserLive.Login`.
- [added] A client's live copy of its account carries the player card's title, badge and mark (`card` on the `updated` push), so it follows a new title at once.
- [changed] A page title too long for a search result with the site's name after it goes without the name.
- [changed] App store payments: renewals extend the entitlement, Play subscriptions and plan changes are followed and acknowledged, and named test accounts can buy in production.
- [changed] A slow connection keeps its WebSocket: a page waits 8 seconds for it before long polling, not 2.5, and the next page tries it again.
- [changed] The theme switch offers System, Light and Dark, so a reader can go back to following their device. It is in the footer for a visitor, no longer in the navbar. **Hosts:** translate "Theme", "System theme", "Light theme" and "Dark theme"; a custom switch sends `phx:set-theme` with `{theme}` in place of `phx:toggle-theme`.
- [changed] The Back button goes one step up, to its link, and no longer through history; come from that page, it is as the reader left it. **Hosts:** name the pages one should return to instead with `from` on `back_link`.
- [changed] Every popup, menu and confirmation has its title and an X at the top. **Hosts:** open your own with `<.pop_head title={…} />` (`<.pop_close />` for the X alone); see `/ui`.
- [changed] One backdrop under every overlay, and panels, cards, menus and links hold still in Safari.
- [added] A navbar link can stand for several pages: its `pages` are a row of tabs on each of them, with their counts, as on Quests and Leaderboards. The link shows their total and leads to the one last open in that browser, before any to the first with something waiting. A page can put its own tabs in the phone's tab bar (`tabs`). **Hosts:** a page of yours under such a link adds `<GamendWeb.HostLayoutNavigation.page_tabs />`.
- [changed] The navbar fits small screens: the language menu opens from the bar's end, a visitor's bar shows Register alone under 1024px, and the side rail's links stand closer on a short screen, with no line between its groups. The side menu keeps its scroll from page to page. Counts and status marks sit on their icon's corner. **Hosts:** `--nav-active-bg` and `--nav-active-edge` recolor the open page's link; a `navigation.sizes` row can ask for a height too (`"1536x820": "sidebar"`): a shorter window keeps the rail.
- [changed] The navbar's quest count and a player's place in the matchmaking queue come from the cache: no query per page. `Matchmaking.queued_params/1` is the read to show a search with. A cached key-value read is a third faster. **Hosts:** `computed_rows` is read once; code that sets it while the node runs (a test) calls `Gamend.KV.Computed.reload/0` after.
- [changed] The Balaur SDK says why a provider was not linked: `auth::link` answers "" once linked, else the server's code (`provider_already_linked` when another account holds it) or `cancelled`, `timed_out`, `failed`. **Games:** it answered a boolean; compare with "".
- [fixed] A restart under load no longer stalls the server: a value kept on first use (icons, asset hashes, endpoint options, a locale's theme, content) is written by one request, not by every request that arrived together. **Hosts:** fill a lazy `:persistent_term` with `Gamend.PersistentTerm.fill/3`.
- [fixed] The multi-instance Docker Compose setup connects its instances, so players on different ones see each other live. **Hosts:** put a `RELEASE_COOKIE` in `.env`; if you run several instances your own way, check that they are connected (the Scaling guide).
- [fixed] Deleting a player mid-match no longer fails the match's end, and other writes that could block each other on Postgres (a lobby or a group closing, a refund during a plan change, two crowded clean-ups) wait their turn. **Hosts:** delete a row others reference with `Gamend.Repo.give_way/1`.
- [fixed] A plugin that uses the result of a lock, or asks whether the caller is in a lobby, compiles without false warnings.
- [fixed] An empty password clears a lobby's password instead of setting one, the quests admin refuses JSON it cannot read, and the admin connection totals count signaling channels.
- [fixed] On several nodes, a page told of a change no longer reads the value from before it. A matchmaking ticket too old to keep is cancelled (`expired`) before it is deleted, so its player stops seeing a search.
- [fixed] Players whose match ended and closed its lobby within a minute can queue again at once. **Hosts:** run the migration.
- [fixed] Lobbies hand over to the longest seated member, quick join finds the right lobby, and hidden lobbies stay hidden. **Hosts:** run the migration.
- [fixed] A host's online view follows a guest account made on the page: it is drawn for a visitor on a LiveView's page too, and mounts again as the account's. **Hosts:** an online view mounts for visitors there; it should hold nothing for them.
- [fixed] A visitor whose connection drops just as their first save makes them a guest account keeps both: the page is signed in when it is back, or after a reload. Two open tabs share one account.
- [fixed] Holding the mouse on an open menu no longer lifts its dim on a deployed site.
- [fixed] The notifications page shows a notification's text under its title, such as the reply to a report, no longer names the reader as the sender of the server's own, and keeps its folded sections, open stacks and loaded rows after a refresh.
- [fixed] The narrow sidebar moves a word to the second line whole; only one too wide for it is split with a hyphen.
- [fixed] Prices in currencies without cents, clearer error codes, emails that can really be sent (one the mail service refuses for good is not tried again), and Redis caches with TLS.
- [fixed] The Balaur SDK's log sink goes on sending after the engine rebuilds its script: a held batch and the wait for the next are started again.
- [fixed] Only a refused refresh token (401) signs the player out in the C++, C#, Rust, Unity, Unreal and Godot SDKs. A rate limit (429) or a banned address (403) keeps the session, and in Godot so does a timeout or a server error.
- [fixed] Every SDK decodes protobuf events from a table generated from the server's, with no code per event: C++, C# and Rust now decode notifications read, purchases and entitlements, zero fields arrive as in JSON mode, and JavaScript reads ready-check and member metadata.
- [fixed] Admin → Rate limiting no longer freezes the browser with thousands of tracked addresses: it shows a page of them at a time. Every other list that grew without end or stopped at a fixed number has pages too: WebRTC peers, wallets' items and ledger, vitals, ready checks, a tournament's brackets, GitHub installations and a user's sessions in the admin, and a player's purchases, group invitations and join requests.
- [fixed] A slow request is one the server was slow to answer: the time a client took to send its body no longer counts, so a phone on a poor connection logs no warning.
- [fixed] A Stripe renewal whose card fails keeps the grace days and no more: a period counts as paid when its charge goes through, not when Stripe starts it. A free trial that ended on a declined card kept the whole next period. **Hosts:** keep `charge.succeeded` among the webhook's events.
- [fixed] A deleted account's open pages and game connections close at once, on every tab and device. A page left open went on as an account that was gone.
- [changed] The log says what the minute-by-minute clean-up of lobbies and seats released once per full sweep, not on every cycle.
- [fixed] A deploy restarts Caddy when its Caddyfile changed. Until now it kept the one it started with.
- [fixed] A chat's unread count clears again after the last message read was deleted.
- [fixed] A guest who sets a password on the website stays signed in, and one who registered with a mistyped email can correct it or delete the account. Until now they lost it. A banned account can sign in again to delete itself.
- [fixed] Translations read again in all 28 languages: 174 strings corrected, such as buttons that read as a state ("Open", "Request") and mixed words for a party.
- [security] A Steam sign-in made for another site no longer signs in here. **Hosts:** list every custom domain in `GAMEND_HTTP_OTHER_HOSTS`, or Steam sign-in started on it fails.
- [security] An address that keeps sending through its 429s is banned by itself: 1000 in an hour, for a day. Search engine crawlers are never banned. **Hosts:** many people behind one address who stay over the limit are banned together; raise the number or exempt the address.
- [security] A change of email or password, a linked provider or device and a new API token can take a code from the account's current email (`GAMEND_AUTH_REQUIRE_EMAIL_VERIFICATION`, off by default), in every SDK. **Hosts:** ship the updated SDK before turning it on. The generated `link_provider_request` call takes a body in C++, C#, Rust and Balaur.
- [security] On the website, changing the email or password, linking or removing a provider, making an API token and deleting the account take the emailed code, or a recent sign-in where no code is asked for. With a code, signing in again is no longer needed too. **Hosts:** with codes off, players with an older session are asked to sign in again for these.
- [security] The offer to delete another account that holds the provider being linked lasts 10 minutes. Until now it stayed in the browser's session.
- [security] Logging out of the website signs out the game at `/play` too. Until now its refresh token stayed in the browser and worked for up to 30 days. **Hosts:** run the migration; `Accounts.delete_user_session_token/1` is now `Accounts.end_sign_in/1`.
- [security] A provider's unverified email is not stored (Facebook's never is), an account with an unconfirmed email links nothing, and confirming one removes its device sign-in.
- [security] Who is online shows only to friends and to people in the same lobby, party or group, on the website and in the API. User search sends avatars to signed-in players.
- [security] The public group list no longer announces the deletion of hidden groups.
- [security] The signed-out quest list in the API leaves out the quests a host hides, as the website does.
- [security] Dependencies with known vulnerabilities updated: LiveView, Postgrex, Oban Web and Apple sign-in.
- [security] Dependencies with advisories updated, and CI fails on an advisory.

# November 2026

- [added] Unreal, Unity, Rust and C# SDKs, TypeScript types, and a typed Balaur SDK.
- [added] A game client does what the website does: sign in by code, reset a password, change the email, pick an avatar, read notifications and set preferences. Sessions stay signed in while used, and replies come in the player's language.
- [added] Client logs keep events as rows, and Admin → Vitals ranks devices and screens by frame cost.
- [added] Revenue per month, time spent per account, deletion reasons, every email sent, and purchases that arrive live.
- [added] Computed key-value rows, ratings, redemption codes, leaderboards with player metadata, and reports a host can route.
- [breaking] The game seats a formed match, each error reason has one status, unused pages are left out of the router, and ids are `Ecto.UUID`. **Hosts:** run the migrations and regenerate clients.
- [changed] Every request is checked against its contract, and rules hold under races, with lints for both.
- [changed] One email look, one socket, one stylesheet import, relative times, buttons with icons, file drop and a fixed navigation table.
- [changed] Faster pages: links load as they are pressed, and the navbar and LiveView updates send less.
- [added] Hosting: move a server, convert Postgres to SQLite, and build the release with a bare `docker build .`.

# October 2026

- [added] Results replace lobby snapshots, guests keep their progress, and bans cover accounts, IPs and chat.
- [added] A sidebar and phone tab bar, groups with invite links, leaderboards with several rankings, and quest changes.
- [added] Stripe payments end to end, analytics with an Overview, reports and per-account preferences.
- [added] Hosting: base images, one deploy script, containers and a GitHub App. Host translations fall back to core's.
- [changed] Pages hold up at a million players. Version 1.1 and Nebulex 3.1.
- [breaking] Registering takes no password, and key settings take the key, not a path.
- [removed] IndexNow.
- [fixed] Players dropping at once no longer run a server out of memory.

# September 2026

- [added] Gamend as a download, with a `gamend` command and a C++ SDK.
- [breaking] One response shape across the API.
- [added] API tokens, GitHub sign-in, lockouts, Stripe Managed Payments, site search and more settings.
- [changed] `gamend_core` and `gamend_web` are on Hex.
- [fixed] Reliability and security fixes.

# August 2026

- [added] Plugins in GDScript and Gleam, client logs, player analytics and grouped quests.
- [added] Friends and retention admin pages, a load-test harness and 16 new guides.
- [fixed] Faster logins and matchmaking.

# July 2026

- [breaking] Renamed to Gamend, with UUIDv7 ids and one pagination shape.
- [added] Quests, economy, inventory, object storage, matchmaking, tournaments and push notifications.
- [added] Chat moderation, captcha, data retention and 30 locales.

# April 2026

- [added] Native HTTPS, account activation, sitemap, roadmap page and three new languages.

# March 2026

- [added] Achievements, rate limiting, and WebSocket and WebRTC updates.

# February 2026

- [added] Groups, parties, notifications, chat, the changelog and the blog.
