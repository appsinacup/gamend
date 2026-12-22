# Pages, admin and docs — open items

From the 2026-09-18 proofread of every page, admin screen and doc in this repo.
About 250 findings were fixed in the same pass; these are the ones that need a
decision, touch code outside the page, or could not be verified.

## Bugs found while proofreading

- [ ] **Matchmaking offline grace rarely applies.** A closed socket's tickets
  are cancelled after a 2 s recheck (`Accounts.Online.recheck/2`), so a
  reload or a reconnect keeps its place and a longer drop does not. The
  configured grace (`matchmaking_offline_grace_ms`, `prune_offline/0`) is only
  reached by a player no socket ever closed for. Product call: recheck after
  the grace, or drop the setting.

## Needs a decision

- [ ] Legal pages (terms, privacy, data deletion) are English in all 30
  locales.
- [ ] Admin heading case is mixed (Title Case vs sentence case) across ~40
  pages.
- [ ] Groups admin: when a group has no admin besides the target, promote /
  demote / kick can only say so. A real override needs a new `Groups`
  function.
- [ ] "No results." is the empty state on lists that are not searches
  (`chat_live`, `groups_tab`) — needs per-list empty-state strings.
- [ ] "You're offline" also shows when the server restarts. The string is
  declared in the polyglot host too, so reword both together.
- [ ] Apple's brand rules may require "Sign in with Apple"; the button says
  "Log in with Apple" like every provider.
- [ ] Matchmaking admin: the match id is not a link, because
  `/admin/lobbies` takes no id filter. Add one to link it.

## Not verified

- [ ] Steam ticket login probably needs a Steamworks **publisher** Web API
  key, not the steamcommunity.com/dev key `30-steam-openid.md` describes.
- [ ] `20-apple-sign-in.md`: the optional `GAMEND_OAUTH_APPLE_IOS_CLIENT_ID`
  example does not match the bundle id in step 5.
- [ ] Signaling rate limits on the admin page copy the channel's fallbacks
  (300 / 150); they are not declared settings.

## Translations from this pass

- [ ] The 79 new or reworded strings per locale in `apps/gamend_web/priv/gettext`
  were filled by machine in all 28 locales and want a native reader.
- [~] 52 admin-only strings per locale (the new admin plurals) are left
  English on purpose: admin tooling is not translated.

## Stale text outside the pages

- [ ] `webrtc_lobby_hook` moduledoc names an `after_lobby_updated/1` that does
  not exist, and a comment says "Star" where the code sets mesh.
- [ ] The AutoClose countdown text on the auth success page lives in
  `assets/js/app.js` and is not translatable; pass translated strings from
  `auth_success_live.ex` as data attributes.
