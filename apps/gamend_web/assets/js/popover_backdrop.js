// A tap on an open popover's backdrop (`--backdrop`, gamend.css) only closes
// it, as a tap on a dialog's or a dropdown's does. The browser's light
// dismiss closes it, but a popover's `::backdrop` takes no pointer events,
// so the same tap pressed whatever lay under the dim (2026-12-07). Only
// `auto` popovers: a `manual` one (a toast) closes on its own, and the page
// under it stays live.

const LIGHT = ':popover-open:is([popover=""], [popover="auto"])'

// The button that toggles a popover keeps working: its tap closes it.
function invokesOpen(target) {
  const button = target.closest?.("[popovertarget]")
  const popover = button && document.getElementById(button.getAttribute("popovertarget"))
  return !!popover?.matches(LIGHT)
}

export function startPopoverBackdrop() {
  let swallow = false

  document.addEventListener(
    "pointerdown",
    (event) => {
      const target = event.target
      swallow =
        target instanceof Element &&
        !!document.querySelector(LIGHT) &&
        !target.closest(LIGHT) &&
        !invokesOpen(target)
    },
    true,
  )

  document.addEventListener(
    "click",
    (event) => {
      // A key's or a script's click (`detail` 0) never came from that tap.
      if (!swallow || event.detail === 0) return
      swallow = false
      event.preventDefault()
      event.stopImmediatePropagation()
    },
    true,
  )
}
