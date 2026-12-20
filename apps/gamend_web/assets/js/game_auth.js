// The tokens `/play` hands to the game (`GamendWeb.PlayLive`), which reads them
// from localStorage to start signed in to the website's account.
const KEYS = {accessToken: "gamend_access_token", refreshToken: "gamend_refresh_token"}

// Keeps what the page carries; a signed-out page carries none.
export const GameAuth = {
  mounted() {
    for (const [name, key] of Object.entries(KEYS)) {
      const token = this.el.dataset[name]
      if (token) localStorage.setItem(key, token)
      else localStorage.removeItem(key)
    }
  },
}

// Logging out ends them on the server; this takes them out of the browser too.
export function startGameSignOut() {
  document.addEventListener("click", (event) => {
    if (!event.target.closest?.('[data-method="delete"][data-to*="/users/log_out"]')) return
    for (const key of Object.values(KEYS)) localStorage.removeItem(key)
  }, {capture: true})
}
