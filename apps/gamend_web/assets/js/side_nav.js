// The sidebar's state (`HostLayoutNavigation.side_nav/1`): `<html
// data-side="rail">` where the reader collapsed it. This browser keeps it, as
// it keeps the theme, and `theme-init.js` sets it again before the next page
// paints, so a page never draws the sidebar open and then folds it.

const KEY = "gamend:side"

// Under `xl` (a tablet, a small laptop) the sidebar is only ever the rail,
// its toggle not drawn: open, it left a page's heading too little room
// (Polyglot Pirates, 2026-11-20: the heading is the bar, the navbar's items
// at its end). From `xl` up the reader's choice stands, open by default.
const OPEN_FROM = 1280

// A host's fixed table instead (`<html data-nav-sizes="0:rail
// 1536:sidebar">`, `HostLayoutNavigation.nav_sizes/1`, 2026-11-25): what the
// navigation is from each window width on. `bar` the top bar's links,
// `rail` the sidebar that never opens, `sidebar` the reader's choice. A row
// with a height (`1536x820:sidebar`, 2026-12-23) holds only in a window
// that tall: the open sidebar's last links sat under a short window's edge.
export function sizeMode(root = document.documentElement, width = windowWidth(), height = windowHeight()) {
  const table = root?.dataset?.navSizes
  if (!table) return null
  let mode = null
  for (const row of table.split(" ")) {
    const [from, name] = row.split(":")
    const [fromWidth, fromHeight = 0] = from.split("x")
    if (width >= Number(fromWidth) && height >= Number(fromHeight)) mode = name
  }
  return mode
}

function windowWidth() {
  return typeof window === "undefined" ? Infinity : window.innerWidth
}

function windowHeight() {
  return typeof window === "undefined" ? Infinity : window.innerHeight
}

// Whether the reader's choice stands at this width: from `xl`, or where the
// host's table says `sidebar`.
function choosable(root) {
  const mode = sizeMode(root)
  return mode === null ? windowWidth() >= OPEN_FROM : mode === "sidebar"
}

export function applySavedSide(root = document.documentElement) {
  let saved = null
  try {
    saved = localStorage.getItem(KEY)
  } catch (_) {
    // A browser that keeps nothing opens it on every wide page.
  }
  const fixed = !choosable(root)
  // The toggle not drawn where it could do nothing (`side_nav/1`).
  if (sizeMode(root) !== null) {
    if (fixed) root.dataset.sideFixed = ""
    else delete root.dataset.sideFixed
  }
  const rail = fixed || saved === "rail"
  if (rail === (root.dataset.side === "rail")) return false
  if (rail) root.dataset.side = "rail"
  else delete root.dataset.side
  return true
}

export function toggleSide(root = document.documentElement) {
  const rail = root.dataset.side !== "rail"
  if (rail) root.dataset.side = "rail"
  else delete root.dataset.side

  try {
    localStorage.setItem(KEY, rail ? "rail" : "open")
  } catch (_) {
    // Kept for this page only.
  }
  // The auto layout's bar fits again beside it (`navbar_fit.js`).
  document.dispatchEvent?.(new CustomEvent("gamend:side"))
  return rail
}

// How far down the sidebar is scrolled, kept from one page to the next
// (2026-12-27: a link picked from a scrolled rail left the next page's rail
// back at its top, the link just picked out of sight). The next page draws
// the sidebar anew, a page that is loaded and one opened over the socket
// alike. Kept for this tab only, and read before the next page paints
// (`theme-init.js`), as the sidebar's state is.
const SCROLL_KEY = "gamend:side-scroll"

function sideNav() {
  return document.getElementById("side-nav")
}

function savedScroll() {
  try {
    return Number(sessionStorage.getItem(SCROLL_KEY)) || 0
  } catch (_) {
    // A browser that keeps nothing: the top, on every loaded page.
    return 0
  }
}

function saveScroll(top) {
  try {
    if (top > 0) sessionStorage.setItem(SCROLL_KEY, String(top))
    else sessionStorage.removeItem(SCROLL_KEY)
  } catch (_) {
    // Kept for this page only.
  }
}

// A loaded page's sidebar where the page before left it: set once it is
// parsed whole and the stylesheets are in (it scrolls only when styled),
// whichever comes last, so it is never painted at its top first. Watched
// from the head, as the navbar's fit is (`navbar_fit.js` `fitWhenStyled/0`).
export function restoreSideScroll() {
  const top = savedScroll()
  if (!(top > 0) || typeof MutationObserver !== "function") return

  const check = () => {
    const nav = sideNav()
    // The sidebar is whole once anything after it is parsed.
    if (!nav?.nextElementSibling || !styled()) return
    stop()
    nav.scrollTop = top
  }
  // A page with no sidebar: nothing to scroll.
  const done = () => sideNav() || stop()
  const observer = new MutationObserver(check)
  const stop = () => {
    observer.disconnect()
    document.removeEventListener("load", check, true)
    document.removeEventListener("DOMContentLoaded", done)
  }
  observer.observe(document.documentElement, {childList: true, subtree: true})
  // A stylesheet's `load` reaches a capturing listener on the document.
  document.addEventListener("load", check, true)
  document.addEventListener("DOMContentLoaded", done)
}

function styled() {
  return Array.from(document.querySelectorAll('link[rel="stylesheet"]')).every((link) => link.sheet)
}

// On `document`, not on the button: the sidebar is drawn again with the
// page, and a listener bound to its button would go with it.
export function startSideNav() {
  document.addEventListener("click", (event) => {
    if (event.target.closest?.("[data-side-toggle]")) toggleSide()
  })
  // A page opened over the socket (`live_nav.js`) draws a new sidebar in
  // the old one's place: read from the old one as the move starts, set on
  // the new one as it is put in, before it paints. LiveView says a move is
  // over more than once (the link's, the join's), the first before the new
  // page is in, so the new sidebar is told by not being the old one; a page
  // patched in place keeps its own.
  let from = null
  let top = 0
  window.addEventListener("phx:page-loading-start", () => {
    from = sideNav()
    top = from?.scrollTop ?? 0
  })
  window.addEventListener("phx:page-loading-stop", () => {
    const nav = sideNav()
    if (!nav || nav === from) return
    if (top > 0) nav.scrollTop = top
    from = null
  })
  // A page that is loaded keeps it for the next (`restoreSideScroll/0`).
  window.addEventListener("pagehide", () => {
    const nav = sideNav()
    if (nav) saveScroll(nav.scrollTop)
  })
  // A window resized across `xl`, or into another row of the host's table:
  // the rail, or the reader's choice again.
  const state = () => `${choosable(document.documentElement)}|${sizeMode()}`
  let was = state()
  window.addEventListener?.(
    "resize",
    () => {
      if (state() === was) return
      was = state()
      if (applySavedSide()) document.dispatchEvent?.(new CustomEvent("gamend:side"))
    },
    {passive: true},
  )
}
