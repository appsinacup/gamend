// An open panel (a popover, a `<dialog>`, a `<details>` dropdown) plays its
// opening once. Its fade and scale in come from `@starting-style` or a
// keyframe (a host's motion classes, daisyUI's dropdown and modal), and
// WebKit plays them again whenever the open panel is drawn anew: an
// ancestor hidden for a moment (a fit script measuring a narrower bar), a
// patch that moves it. The panel and its backdrop blinked out and faded
// back in (2026-12-12, the streak's panel on a first load).
//
// So a panel is marked `data-settled` once its opening is under way, two
// frames after it opens, and gamend.css (*One backdrop*) takes its
// transitions and animations off while it carries the mark. Its closing
// takes the mark off first, so it still fades out and opens again with its
// fade.
//
// And a popover that a patch moved or drew anew is open after it, as it
// was: taking a node out of the page closes its popover without a
// `toggle`, so one still counted open but not open is put back.

const SETTLED = "data-settled"
const OPEN_POPOVER = ":popover-open"

// Open popovers by element; their ids find one a patch drew anew.
const openPopovers = new Set()

function settleSoon(panel) {
  requestAnimationFrame(() =>
    requestAnimationFrame(() => {
      if (isOpen(panel)) panel.setAttribute(SETTLED, "")
    }),
  )
}

function isOpen(panel) {
  if (panel.hasAttribute("popover")) return popoverOpen(panel)
  return panel.hasAttribute("open")
}

function popoverOpen(panel) {
  try {
    return panel.matches(OPEN_POPOVER)
  } catch {
    return false
  }
}

function unsettle(panel) {
  if (panel.hasAttribute(SETTLED)) panel.removeAttribute(SETTLED)
}

// A popover counted open that is not: moved by a patch (still in the page,
// closed) or drawn anew (gone, its id on a new node). Shown again, already
// settled, so nothing plays.
function restorePopovers() {
  for (const panel of [...openPopovers]) {
    const now = panel.isConnected ? panel : panel.id && document.getElementById(panel.id)
    if (now !== panel) openPopovers.delete(panel)
    if (!now?.hasAttribute?.("popover") || popoverOpen(now)) continue

    now.setAttribute(SETTLED, "")
    try {
      now.showPopover()
      openPopovers.add(now)
    } catch {
      unsettle(now)
    }
  }
}

// LiveView's `dom.onBeforeElUpdated`: a patch draws the server's
// attributes, which never carry the mark, so a settled panel keeps it.
export function keepSettled(from, to) {
  if (from.hasAttribute?.(SETTLED) && to.setAttribute) to.setAttribute(SETTLED, "")
}

export function startPanelSettle() {
  // A popover's open and close. `beforetoggle` comes before the change, in
  // time to take the mark off for its fade out; neither bubbles.
  document.addEventListener(
    "beforetoggle",
    (event) => {
      if (event.newState === "closed") {
        unsettle(event.target)
        openPopovers.delete(event.target)
      }
    },
    true,
  )
  document.addEventListener(
    "toggle",
    (event) => {
      const panel = event.target
      if (!(panel instanceof Element) || !panel.hasAttribute("popover")) return
      if (event.newState === "open") {
        openPopovers.add(panel)
        if (!panel.hasAttribute(SETTLED)) settleSoon(panel)
      }
    },
    true,
  )

  // A dialog's or a details' `open`, in every browser: the observer runs
  // before the next style, so the mark is off before the closing starts.
  // And any patch of the page: a popover it took out is put back.
  new MutationObserver((records) => {
    let nodes = false
    for (const record of records) {
      if (record.type === "childList") {
        nodes = true
        continue
      }
      const panel = record.target
      if (panel.hasAttribute("popover")) continue
      if (panel.hasAttribute("open")) settleSoon(panel)
      else unsettle(panel)
    }
    if (nodes && openPopovers.size) restorePopovers()
  }).observe(document.documentElement, {
    subtree: true,
    childList: true,
    attributes: true,
    attributeFilter: ["open"],
  })

  // Open in the server's first page (a dialog drawn open).
  for (const panel of document.querySelectorAll("dialog[open], details[open]")) settleSoon(panel)
}
