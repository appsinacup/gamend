// A navbar link that stands for several pages (a link's `"pages"`,
// `HostLayoutNavigation.page_tabs/1`: a host's Rewards) leads to the one the
// reader was on last, whatever was open there: a board, its tab, a filter.
// On one of those pages already, it does nothing.
//
// The link names its pages (`data-pages`, paths apart by a space, in the
// page's language) and itself (`data-pages-of`). This browser keeps the last
// one as its place among them and what its address had past it, so it opens
// in whatever language the site is in by then. With none kept, the link
// leads where the server put it.

const KEY = "gamend:page:"

// Where `url` stands among `pages`: `{page, rest}`, its page's index and the
// address past that page's path; null where none of them holds it.
export function placeOf(pages, url) {
  let found = null
  pages.forEach((path, page) => {
    const under = url.pathname === path || url.pathname.startsWith(path + "/")
    if (under && (found === null || path.length > pages[found.page].length)) {
      found = {page, rest: url.pathname.slice(path.length) + url.search}
    }
  })
  return found
}

// The address of a kept `place` among `pages`; null where it names none.
export function addressOf(pages, place) {
  const path = pages[place?.page]
  const rest = place?.rest
  if (typeof path !== "string" || typeof rest !== "string") return null
  return rest === "" || rest[0] === "/" || rest[0] === "?" ? path + rest : null
}

function pagesOf(link) {
  return (link.getAttribute("data-pages") || "").split(/\s+/).filter(Boolean)
}

function kept(name) {
  try {
    return JSON.parse(localStorage.getItem(KEY + name))
  } catch (_) {
    // A browser that keeps nothing: the server's link stands.
    return null
  }
}

function keep(name, place) {
  try {
    localStorage.setItem(KEY + name, JSON.stringify(place))
  } catch (_) {
    // As above.
  }
}

export function startPageLink(doc = document, win = window) {
  // Each link's pages by its name, as last drawn: LiveView says it moved
  // (`phx:navigate`) before the new page's menu is there to read.
  const known = new Map()
  const note = (href) => {
    for (const link of doc.querySelectorAll("a[data-pages]")) {
      known.set(link.getAttribute("data-pages-of"), pagesOf(link))
    }
    const url = new URL(href, win.location.href)
    for (const [name, pages] of known) {
      const place = placeOf(pages, url)
      if (place) keep(name, place)
    }
  }
  note(win.location.href)
  win.addEventListener("phx:navigate", (event) => note(event.detail?.href || win.location.href))

  const pressed = (event) => event.target?.closest?.("a[data-pages]")

  // Before the press is read, so a new tab and a page fetched ahead
  // (`live_nav.js`) are the page kept too.
  const aim = (event) => {
    const link = pressed(event)
    const address = link && addressOf(pagesOf(link), kept(link.getAttribute("data-pages-of")))
    if (address) link.setAttribute("href", address)
  }
  for (const name of ["pointerdown", "focusin", "click"]) doc.addEventListener(name, aim, true)

  doc.addEventListener(
    "click",
    (event) => {
      const link = pressed(event)
      if (!link || event.button !== 0) return
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
      if (placeOf(pagesOf(link), new URL(win.location.href))) event.preventDefault()
    },
    true,
  )
}
