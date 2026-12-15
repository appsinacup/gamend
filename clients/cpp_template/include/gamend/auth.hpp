// Signing in, and staying signed in.
//
// Gamend issues a short-lived access token (`expires_in`, 15 minutes by
// default) and a refresh token (30 days by default). `Auth` keeps both, refreshes the access token when
// three quarters of its life have passed, and `Rest` refreshes once more on
// a 401. The game keeps the session between runs where its platform keeps
// secrets: `on_session_changed` hands it over, `restore` takes it back.
#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>

#include "gamend/export.hpp"
#include "gamend/response.hpp"
#include "gamend/rest.hpp"
#include "gamend/session.hpp"

namespace gamend {

namespace detail {
struct Core;
}

struct AuthResult {
  bool ok = false;
  /// Why it failed: the server's code (`invalid_credentials`, ...) or what
  /// went wrong before it answered. Empty on success.
  std::string error;
  /// The session signed in with; empty unless `ok`.
  Session session;
  /// The last reply behind the result, for its `message()` or `errors()`.
  Response response;
};

using AuthCallback = std::function<void(const AuthResult&)>;
using SessionListener = std::function<void(const std::optional<Session>& session)>;

class GAMEND_EXPORT Auth {
 public:
  explicit Auth(detail::Core& core);
  ~Auth();
  Auth(const Auth&) = delete;
  Auth& operator=(const Auth&) = delete;

  /// Any string; an unknown id makes an anonymous account when the server
  /// has device sign-in enabled (its default).
  void login_device(std::string device_id, AuthCallback done = {});
  void login_email(std::string email, std::string password, AuthCallback done = {});
  /// A new account with an email, and no password yet. Not a sign-in, as
  /// `login_device` is: the session does not change, and `done` gets the new
  /// account (`models::Registration`). The server emails a link and a
  /// six-digit code; `confirm_registration` takes the code and the password
  /// the player chooses, and signs in. A password is never sent here: anyone
  /// can type any address, and a password chosen before the inbox is proved
  /// would let them into the account once its owner confirmed it.
  void register_email(std::string email, Callback done = {});
  /// `register_email` with the username the player picked. The server picks
  /// one when `username` is empty.
  void register_email(std::string email, std::string username, Callback done);
  /// Confirm a `register_email` account with the code from its email, set
  /// its password, and sign in. Fails with `invalid_code` for a wrong, spent
  /// or expired code, `account_locked` after too many wrong ones (the code is
  /// then void: `resend_confirmation`), or `validation_failed` for a password
  /// the server refuses, which costs no attempt.
  void confirm_registration(std::string email, std::string code, std::string password,
                            AuthCallback done = {});
  /// Email a `register_email` account a new code; only the newest works.
  /// Always succeeds, whether or not the address has an account waiting.
  void resend_confirmation(std::string email, Callback done = {});
  /// Email six digits that `login_with_code` signs in with: an emailed
  /// magic link, for a game with no page to open one in. Only the newest code
  /// works. Always succeeds, whether or not the address has an account.
  void request_login_code(std::string email, Callback done = {});
  /// Sign in with the code `request_login_code` emailed. Fails with
  /// `invalid_code` for a wrong, spent or expired code (or an address with no
  /// account), `account_locked` after too many wrong ones.
  void login_with_code(std::string email, std::string code, AuthCallback done = {});
  /// A password forgotten: email six digits that `reset_password` takes with
  /// the new password. Only the newest code works. Always succeeds, whether
  /// or not the address has an account.
  void request_password_reset(std::string email, Callback done = {});
  /// Set a new password with the code `request_password_reset` emailed, and
  /// sign in. Every earlier token of the account is revoked. Fails with
  /// `invalid_code`, `account_locked`, or `validation_failed` for a password
  /// the server refuses, which costs no attempt.
  void reset_password(std::string email, std::string code, std::string password,
                      AuthCallback done = {});
  /// Ask to change the signed-in account's email (a guest's first one too):
  /// the new address is emailed six digits for `confirm_email_change`, and
  /// nothing changes until they come back. `current_password` is required
  /// when the account has a password (`invalid_current_password`); empty
  /// sends none.
  void request_email_change(std::string email, std::string current_password = {},
                            Callback done = {});
  /// `request_email_change` with the code `request_email_code` emailed.
  void request_email_change(std::string email, std::string current_password,
                            std::string email_code, Callback done);
  /// Email six digits to the address the account has now. A server that
  /// requires email verification answers `email_code_required` to a change of
  /// email or password and to linking a provider or a device: ask for a code
  /// here, and make the change again with it (`email_code` in the body of a
  /// call made through `rest()`). Each change takes a new code. Fails with
  /// `email_not_confirmed` (no confirmed address) or `account_locked`.
  void request_email_code(Callback done = {});
  /// Take the new address with the code `request_email_change` emailed. The
  /// change revokes the account's tokens, so the answer is a new session,
  /// adopted as a sign-in's is. Fails with `wrong_code` (422, not 401: the
  /// session is still good) or `account_locked`.
  void confirm_email_change(std::string code, AuthCallback done = {});
  /// A Steam session ticket (`ISteamUser::GetAuthTicketForWebApi`, hex).
  void login_steam(std::string ticket, AuthCallback done = {});
  /// A Google ID token from the platform's own Google sign-in (Android,
  /// iOS, the web's): no page to open. Its audience must be one of the
  /// server's Google client ids.
  void login_google(std::string id_token, AuthCallback done = {});
  /// The authorization code of the native Sign in with Apple flow (iOS,
  /// macOS): no page to open.
  void login_apple(std::string code, AuthCallback done = {});
  /// Sign in through a provider (`google`, `discord`, `apple`, ...): opens
  /// its page with `Config::open_url`, then asks the server every
  /// `sign_in_poll` whether the player finished, until `sign_in_timeout`.
  /// Always a sign-in, even for a player signed in already.
  void sign_in(std::string provider, AuthCallback done = {});
  /// Link a provider to the signed-in account through its page, as
  /// `sign_in` signs in through it. `done` gets the final link status: ok
  /// once linked, else its code (`provider_already_linked`, ...). The session
  /// does not change.
  void link(std::string provider, Callback done = {});
  /// `link` with the code `request_email_code` emailed.
  void link(std::string provider, std::string email_code, Callback done);
  /// Link Steam to the signed-in account with a session ticket. `done` gets
  /// the current user, whose `linked_providers` now has `steam`.
  void link_steam(std::string ticket, Callback done = {});
  /// `link_steam` with the code `request_email_code` emailed.
  void link_steam(std::string ticket, std::string email_code, Callback done);
  /// Stop waiting for a provider; its callback gets `cancelled`.
  void cancel_sign_in();

  /// Trade the refresh token for a fresh access token now. Automatic; call
  /// it only to check a restored session is still good.
  void refresh(AuthCallback done = {});
  /// Trade a kept session's refresh token for a fresh session, without
  /// adopting it: to check another account before switching to it. The
  /// session in hand, the socket and `on_session_changed` are left alone;
  /// `restore` the session `done` gets to switch. `restore` does not call
  /// `on_session_changed`, so keep it yourself. A refused one fails with
  /// `response.status` 401, and one with no refresh token with
  /// `missing_refresh_token`, nothing sent; any other failure says nothing
  /// about the session, so ask again later.
  void refresh_session(const Session& session, AuthCallback done);
  /// Revoke the session on the server, then forget it here, whatever the
  /// server answered.
  void logout(AuthCallback done = {});
  /// Forget the session here only.
  void forget();
  /// Adopt a session a previous run kept. A token that lapsed, or lapses
  /// within a minute, is refreshed on the next `poll()`.
  void restore(Session session);

  std::optional<Session> session() const;
  bool signed_in() const;
  /// Called, in `poll()`, whenever the session is set, refreshed or
  /// dropped, so the game can keep it. Not called for `restore`.
  void on_session_changed(SessionListener listener);

 private:
  friend class Rest;
  friend class Realtime;
  struct State;

  std::string bearer() const;
  /// Refresh (joining one in flight), then `next(true)`; `next(false)`
  /// when there is no refresh token or the refresh failed.
  void refresh_then(std::function<void(bool refreshed)> next);
  /// Who a call goes as. `guest`: a sign-in the server merges a guest into
  /// (`login`, `register/confirm`, the code sign-ins, `/auth/*`), sent with the
  /// session held, if any, renewed first when it lapses, and never refreshed on
  /// a 401: the server reads the token only when it is a guest's, ignores any
  /// other, and a 401 there is the sign-in's own answer.
  enum class Caller { anonymous, guest, player };

  /// POST `body` to `path` and adopt the session it answers.
  void sign_in_with(std::string path, Body body, AuthCallback done,
                    Caller caller = Caller::anonymous);
  /// Renew a session that has lapsed, or lapses within a minute, then
  /// `next`, whatever the renewal answered.
  void renewed_then(std::function<void()> next);
  void adopt(Session session, bool notify);
  void clear();
  void schedule_refresh();
  /// Open the page `start_path` answers, then poll `status_path` + its
  /// session id until the player is done there. `finish` gets the completed
  /// status reply, or a reply whose `error` says why not. One page at a time:
  /// a second cancels the first.
  /// `start` sends the first call; the polls go as the player only when it
  /// is `player` (a link).
  void provider_page(std::string start_method, std::string start_path, std::string status_path,
                     Caller start, Callback finish, Body start_body = Body::none());
  void poll_page(std::uint64_t attempt, std::string status_path, bool authenticated,
                 std::chrono::milliseconds deadline);
  void end_page(std::uint64_t attempt, Response response);
  void send(Caller caller, std::string_view method, std::string path, Body body,
            Callback done);

  detail::Core& core_;
  std::unique_ptr<State> state_;
};

}  // namespace gamend
