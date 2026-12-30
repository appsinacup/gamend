// The Back button (`CoreComponents.back_link/1`, `data-back`) goes to its
// link, one step up the page's own trail (user, 2026-12-30: never through
// history). When that parent is also the page the reader just left, Back
// returns to that entry instead of loading a new one, so the list is as they
// left it: its scroll, its filters.
//
// A page that is opened from anywhere, or from the end of something, names
// the pages it goes back to (`data-back-from`, paths apart by a space: a
// path stands for itself and all under it, `/` for every page): come from
// one of those, Back returns there; from any other, its link.
//
// The page just left is the nearest history entry of another path, sign-in
// pages apart. The Navigation API lists this tab's entries of this origin,
// contiguous with the current one, so none behind the current entry means
// the reader arrived from outside. Each entry is tagged with the page's
// language as it is entered: a locale switch is a new page in another
// language, and Back must not switch it back. An untagged entry (from before
// this script, or a browser that dropped the state) is not trusted.
//
// A browser without the Navigation API, or one whose entries carry no tag,
// gets the page's own record instead (2026-10-16): the same-site page that
// linked to this one (`document.referrer`, when the tab has an entry before
// this one), then every LiveView navigation since (`phx:navigate`). It is
// walked the same way, and `history.go` goes there.

const LANG_KEY = "gamend_lang"

// Sign-in pages are a detour, never a place to go back to: walked past.
const AUTH_PATH = /(^|\/)users\/(log_in|register|confirm|settings\/confirm_email)(\/|$)/

export function pathOf(url) {
  if (typeof url !== "string" || url === "") return null
  try {
    const path = new URL(url, "http://x").pathname
    return path.length > 1 ? path.replace(/\/+$/, "") : path
  } catch (_) {
    return null
  }
}

export function isAuthPath(path) {
  return AUTH_PATH.test(path || "")
}

// A path's locale prefix (`/ro/games` → "ro", `/games` → ""): the record's
// stand-in for the language tag.
const LOCALE_PREFIX = /^\/([a-z]{2}(?:_[a-z]{2})?)(?=\/|$)/i

export function localeOf(path) {
  const match = LOCALE_PREFIX.exec(path || "")
  return match ? match[1].toLowerCase() : ""
}

// Where Back may return to rather than load its link: the link's own page,
// and what `from` names (`data-back-from`).
export function returnsTo(href, from) {
  const parent = pathOf(href)
  const roots = (from || "").split(/\s+/).map(pathOf).filter((root) => root !== null)
  return (path) =>
    path === parent || roots.some((root) => root === "/" || path === root || path.startsWith(root + "/"))
}

// How many entries back the page's own record says to go (0: the link).
// `trail` is paths oldest first, `index` the current one's; walked as
// `backEntry/3` walks the Navigation API's entries.
export function fallbackSteps(trail, index, returns) {
  if (!Array.isArray(trail) || !Number.isInteger(index) || index < 1 || index >= trail.length) {
    return 0
  }

  const here = trail[index]
  if (typeof here !== "string") return 0

  for (let i = index - 1; i >= 0; i--) {
    const path = trail[i]
    if (typeof path !== "string") return 0
    if (path === here || isAuthPath(path)) continue
    return localeOf(path) === localeOf(here) && returns(path) ? index - i : 0
  }

  return 0
}

// The record: the page loaded, the same-site page before it, and every
// LiveView navigation since. A pop to an entry it never saw restarts it.
function startRecord(win, doc) {
  const record = {trail: [], index: 0}
  const here = pathOf(win.location.href)
  if (here === null) return record
  record.trail = [here]

  let referrer = null
  try {
    const url = new URL(doc.referrer)
    if (url.origin === win.location.origin) referrer = pathOf(url.href)
  } catch (_) {}

  if (referrer !== null && referrer !== here && win.history.length > 1) {
    record.trail.unshift(referrer)
    record.index = 1
  }

  win.addEventListener("phx:navigate", (event) => {
    const detail = (event && event.detail) || {}
    const path = pathOf(detail.href || win.location.href)
    if (path === null) return

    if (detail.pop) {
      const step = detail.direction === "backward" ? -1 : 1
      const index = record.index + step
      if (record.trail[index] === path) {
        record.index = index
      } else {
        record.trail = [path]
        record.index = 0
      }
    } else {
      record.trail = record.trail.slice(0, record.index + 1).concat(path)
      record.index = record.trail.length - 1
    }
  })

  return record
}

// The entry Back returns to, or null for its link. `entries` are
// `{key, url, lang}` oldest first, `index` the current one's, `returns`
// whether a path is one to return to (`returnsTo/2`). Entries of the
// current page (the same path under another query: a game's settings, a
// search) are walked past, so Back leaves the page.
export function backEntry(entries, index, lang, returns) {
  if (!Array.isArray(entries) || !Number.isInteger(index) || index < 1 || index >= entries.length) {
    return null
  }

  const here = pathOf(entries[index]?.url)
  if (here === null) return null

  for (let i = index - 1; i >= 0; i--) {
    const entry = entries[i]
    const path = pathOf(entry?.url)
    if (path === null) return null
    if (path === here || isAuthPath(path)) continue
    return entry.lang === lang && returns(path) ? entry : null
  }

  return null
}

function stateOf(entry) {
  try {
    const state = entry.getState()
    return state && typeof state === "object" ? state : null
  } catch (_) {
    return null
  }
}

export function startBackLink(win = window, doc = document) {
  const record = startRecord(win, doc)
  const nav = win.navigation
  const api = !!nav && typeof nav.entries === "function" && typeof nav.traverseTo === "function"
  const lang = doc.documentElement.lang || ""

  // The Back link a plain click is on, or null.
  const linkOf = (event) => {
    if (event.defaultPrevented || event.button !== 0) return null
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return null
    return event.target && typeof event.target.closest === "function" ? event.target.closest("a[data-back]") : null
  }

  // Back by the page's own record; false when it has nowhere to go.
  const backByRecord = (event, returns) => {
    const steps = fallbackSteps(record.trail, record.index, returns)
    if (!steps) return false
    event.preventDefault()
    event.stopPropagation()
    win.history.go(-steps)
    return true
  }

  if (!api) {
    win.addEventListener(
      "click",
      (event) => {
        const link = linkOf(event)
        if (link) backByRecord(event, returnsTo(link.href, link.dataset.backFrom))
      },
      true,
    )
    return
  }

  // Every entry this document enters: the first load, a live navigation's
  // `pushState`, a return to an entry made before.
  const tag = () => {
    const entry = nav.currentEntry
    if (!entry) return
    const state = stateOf(entry)
    if (state && state[LANG_KEY] === lang) return
    try {
      nav.updateCurrentEntry({state: {...(state || {}), [LANG_KEY]: lang}})
    } catch (_) {}
  }

  tag()
  nav.addEventListener("currententrychange", tag)

  // Capture on `window`: ahead of LiveView's own link handler, which would
  // otherwise follow a `navigate` link over the socket.
  win.addEventListener(
    "click",
    (event) => {
      const link = linkOf(event)
      if (!link) return
      const returns = returnsTo(link.href, link.dataset.backFrom)

      const current = nav.currentEntry
      if (!current) return

      const entries = nav.entries().map((entry) => ({
        key: entry.key,
        url: entry.url,
        lang: stateOf(entry)?.[LANG_KEY],
      }))

      const target = backEntry(entries, current.index, lang, returns)
      if (!target) {
        backByRecord(event, returns)
        return
      }

      event.preventDefault()
      event.stopPropagation()

      // An entry that cannot be reached any more: the link, as without this.
      nav.traverseTo(target.key).committed.catch(() => win.location.assign(link.href))
    },
    true,
  )
}
