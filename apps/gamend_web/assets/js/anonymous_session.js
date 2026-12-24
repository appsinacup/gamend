// The anonymous account a page made for a signed-out visitor
// (`GamendWeb.UserAuth.ensure_user/1`) arrives as `phx:gamend:anonymous_session`
// with an encrypted session token. A LiveView cannot write the session cookie,
// so this posts the token to `/users/anonymous_session`, which can, and then
// reconnects the socket: the socket read the session when it connected, and
// until it reconnects every page it mounts would still see a signed-out
// visitor. Nothing pops up to say an account was made (user, 2026-11-17).
//
// Until the cookie is written the browser does not hold the account, so a post
// that fails is made again. A page that lost its connection first is sent the
// token again when it is back (`GamendWeb.Auth.GuestSession`).
export const ANONYMOUS_SESSION_PATH = "/users/anonymous_session"

// How long after each failed post the next one goes out. The token is good for
// five minutes, and so is this.
const RETRY_MS = [1000, 3000, 10000, 30000, 60000, 120000]

export function startAnonymousSession({getLiveSocket, fetchImpl, wait} = {}) {
  // One token at a time, the last: two views of a page can each be sent it,
  // and a post left hanging by a lost connection gives way to the new one.
  let current = null

  window.addEventListener("phx:gamend:anonymous_session", (event) => {
    const token = event?.detail?.token
    if (typeof token !== "string" || token === "") return
    current?.abort()
    current = new AbortController()
    return stampAnonymousSession(token, {getLiveSocket, fetchImpl, wait, signal: current.signal})
  })
}

export async function stampAnonymousSession(token, {getLiveSocket, fetchImpl, wait = pause, signal} = {}) {
  for (const ms of [0, ...RETRY_MS]) {
    if (ms) await wait(ms)
    if (signal?.aborted) return false
    const response = await post(token, fetchImpl, signal)
    if (signal?.aborted) return false

    if (response?.ok) {
      const liveSocket = getLiveSocket?.()
      if (liveSocket) liveSocket.disconnect(() => liveSocket.connect())
      return true
    }

    // No answer, a server in trouble and a rate limit pass. A refusal stands
    // however often it is asked: the server logs it.
    if (response && response.status !== 429 && !(response.status >= 500)) return false
  }

  console.warn("guest session not written: no answer to its posts")
  return false
}

const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

// The answer, or null for none.
async function post(token, fetchImpl = (...args) => fetch(...args), signal) {
  const csrf = document.querySelector("meta[name='csrf-token']")?.getAttribute("content") || ""

  try {
    return await fetchImpl(ANONYMOUS_SESSION_PATH, {
      method: "POST",
      credentials: "same-origin",
      headers: {"content-type": "application/json", "x-csrf-token": csrf},
      body: JSON.stringify({token}),
      signal,
    })
  } catch (_error) {
    return null
  }
}
