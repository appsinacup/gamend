// `page_link.js`: a link of several pages leads to the one the reader was on
// last, and does nothing on one of them.
import {beforeEach, test} from "node:test"
import assert from "node:assert/strict"

import {addressOf, placeOf, startPageLink} from "../page_link.js"

const PAGES = ["/quests", "/pirate_pass", "/leaderboards"]
const at = (path) => new URL(path, "https://site.test")

const store = new Map()
globalThis.localStorage = {
  getItem: (key) => store.get(key) ?? null,
  setItem: (key, value) => store.set(key, value),
}
beforeEach(() => store.clear())

// A page at `path` with the link on it, as far as the script looks.
function page(path, pages = PAGES, href = "/quests") {
  const attributes = {"data-pages": pages.join(" "), "data-pages-of": "Rewards", href}
  const link = {
    getAttribute: (name) => attributes[name],
    setAttribute: (name, value) => (attributes[name] = value),
  }
  link.closest = () => link
  const heard = {}
  const hear = (name, run) => (heard[name] ||= []).push(run)
  const win = {location: {href: at(path).href}, addEventListener: hear}
  let drawn = [link]
  startPageLink({querySelectorAll: () => drawn, addEventListener: hear}, win)
  const press = (event = {}) => {
    const click = {target: link, button: 0, stopped: false, preventDefault: () => (click.stopped = true), ...event}
    for (const name of ["pointerdown", "click"]) heard[name].forEach((run) => run(click))
    return click.stopped ? null : attributes.href
  }
  // LiveView tells of the move before the next page's menu is drawn.
  const move = (to) => {
    win.location.href = at(to).href
    drawn = []
    heard["phx:navigate"].forEach((run) => run({detail: {href: win.location.href}}))
    drawn = [link]
  }
  return {press, move}
}

test("a page is found among them with what its address had past it", () => {
  assert.deepEqual(placeOf(PAGES, at("/leaderboards/distance?period=all")), {page: 2, rest: "/distance?period=all"})
  assert.deepEqual(placeOf(PAGES, at("/quests")), {page: 0, rest: ""})
  assert.equal(placeOf(PAGES, at("/quests_old")), null)
  assert.equal(placeOf(PAGES, at("/")), null)
})

test("only an address under one of them is made of what was kept", () => {
  assert.equal(addressOf(PAGES, {page: 2, rest: "/distance"}), "/leaderboards/distance")
  for (const place of [null, {}, {page: 9, rest: ""}, {page: 0, rest: ".evil.test"}, {page: 0}]) {
    assert.equal(addressOf(PAGES, place), null)
  }
})

test("it leads where the server put it, then to the page last open", () => {
  assert.equal(page("/").press(), "/quests")
  page("/leaderboards/distance?period=all")
  assert.equal(page("/games").press(), "/leaderboards/distance?period=all")
  page("/pirate_pass")
  assert.equal(page("/games").press(), "/pirate_pass")
})

test("a page moved to over the socket is the last one too", () => {
  page("/leaderboards").move("/leaderboards/distance")
  assert.equal(page("/games").press(), "/leaderboards/distance")
})

test("on one of them it does nothing, but opens in a new tab", () => {
  const board = page("/leaderboards/distance")
  assert.equal(board.press(), null)
  assert.equal(board.press({metaKey: true}), "/leaderboards/distance")
})

test("the page kept opens in the language the site is in", () => {
  page("/leaderboards/distance")
  const romanian = PAGES.map((path) => "/ro" + path)
  assert.equal(page("/ro/games", romanian, "/ro/quests").press(), "/ro/leaderboards/distance")
})
