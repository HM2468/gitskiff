import { Controller } from "@hotwired/stimulus"

// The flyout menu of a namespace shell (layouts/application,
// layouts/profile_settings) is a flyout of the icon rail, not a column of the
// layout: the pointer resting on the rail — or the focus reaching the rail or
// the menu — opens the menu, and it folds back once the pointer and the focus
// have both left them. It covers the content instead of pushing it, so a
// hover never reflows the page.
//
//   <div class="gs-workspace" data-controller="flyout-menu sidebar-resize"
//        data-flyout-menu-key-value="team:acme">
//     <aside id="gs-namespace-sidebar" data-flyout-menu-target="rail">…</aside>
//     <aside id="gs-flyout-menu" data-flyout-menu-target="menu"
//            data-sidebar-resize-target="sidebar">…</aside>
//     <div class="gs-workspace-content">…</div>
//   </div>
//
// modules/shell.css ("Flyout menu") draws the menu and its motion, and keeps
// it the in-flow column it always was without a fine pointer or below 768px —
// there the menu is always visible and this controller only moves the
// highlight.
//
//   - hover intent: the menu opens OPEN_DELAY after the pointer comes onto
//     the rail and folds CLOSE_DELAY after the pointer has left both the rail
//     and the menu, so a pointer crossing the gap between them, or slipping
//     out, never drops it. Once open, the menu itself keeps it open; only the
//     rail opens a folded menu, so a pointer parked where the menu would
//     appear never summons it;
//   - the focus counts as presence: focusing anything in the rail or the menu
//     opens it, it stays while the focus is inside, and Escape folds it and
//     returns the focus to the rail's selected item;
//   - Turbo replaces the body on every visit, and the new body never sees the
//     pointer arrive: the pointer's place is tracked from the document across
//     the swap (the search box keeps its typing the same way), and a menu
//     whose predecessor was open under the pointer opens at once, without the
//     motion — it seems to stay put while the page changes under it;
//   - the selected highlights glide: the rail tile of the new page starts
//     where the tile the previous page had selected sat, and the menu's
//     selected row where that page's row sat when the menu is back at once.
//     The previous positions are read from sessionStorage, keyed by the
//     namespace (the rail) and by the rail tile the row's navigation sits
//     under (the lists of the My resources tile share one navigation), so
//     another namespace, another navigation or a page loaded afresh never
//     animates;
//   - as a flyout the menu is a card beside the selected rail tile, only as
//     tall as its rows (place): it follows the tile, and moves up when its
//     rows would run past the shell's bottom edge.
const OPEN_DELAY = 80         // hover intent
const CLOSE_DELAY = 250       // grace after the pointer leaves
const SLIDE_MS = 220          // the highlights' glide (modules/shell.css)
const VISIT_WINDOW = 10_000   // a glide only follows a Turbo visit of the last moments
const STORAGE_KEY = "gitskiff:flyout-menu-slide"
const CARD_MARGIN = 8         // the card's distance from the shell's top and bottom edges
// The shell.css media query that makes the menu a flyout (the in-flow menu of
// the other screens scrolls like any pane)
const FLYOUT = window.matchMedia("(hover: hover) and (pointer: fine) and (min-width: 768px)")

// The menu of the page follows the pointer from the document
const menus = new Set()
const pointer = { x: -1, y: -1, type: null }

// Whether the menu of the page just left was open under the pointer. The menu
// that connects in the same Turbo render reads it once, and turbo:render
// drops it right after, so a pointer merely parked where a menu would appear
// never opens the menu of a later page.
let carriedOpen = false
let visitStartedAt = 0

document.addEventListener("pointermove", track, { passive: true })
document.addEventListener("pointerdown", track, { passive: true })
document.addEventListener("pointerup", track, { passive: true })
document.addEventListener("pointercancel", track, { passive: true })

function track(event) {
  pointer.x = event.clientX
  pointer.y = event.clientY
  pointer.type = event.pointerType
  for (const menu of menus) menu.pointerMoved(pointer.x, pointer.y)
  if (event.type === "pointerup" || event.type === "pointercancel") {
    for (const menu of menus) menu.pointerReleased()
  }
}

// Off the window straight from the rail (it sits at the viewport's left edge)
// no event inside the document reports where the pointer went
document.documentElement.addEventListener("mouseleave", () => {
  if (pointer.type === "touch") return
  pointer.x = -1
  pointer.y = -1
  for (const menu of menus) menu.pointerMoved(pointer.x, pointer.y)
})

document.addEventListener("turbo:visit", () => { visitStartedAt = Date.now() })
document.addEventListener("turbo:render", () => {
  setTimeout(() => { carriedOpen = false }, 0)
})

export default class extends Controller {
  static targets = ["rail", "menu"]
  static values = { key: String }

  connect() {
    if (!this.hasRailTarget || !this.hasMenuTarget) return

    this.rail = this.railTarget
    this.menu = this.menuTarget
    this.onFocusIn = (event) => { if (this.holds(event.target)) this.open() }
    this.onFocusOut = this.onFocusOut.bind(this)
    this.onKey = this.onKey.bind(this)
    this.element.addEventListener("focusin", this.onFocusIn)
    this.element.addEventListener("focusout", this.onFocusOut)
    this.element.addEventListener("keydown", this.onKey)
    menus.add(this)

    // The pointer is wherever its last event left it: on the rail, the menu is
    // due to open (at once when its predecessor was open, else after the
    // intent delay — a page reached by a click that landed before it opened)
    this.pointerIn = this.pointerOn(pointer.x, pointer.y, carriedOpen)
    const atOnce = carriedOpen && this.pointerIn
    this.start(atOnce)
    if (this.pointerIn && !atOnce) this.openTimer = setTimeout(() => this.open(), OPEN_DELAY)
    this.remember()

    // The card follows its rows: a menu widened or narrowed by its handle
    // (its rows wrap), a shell that changes size, or a pointer type or width
    // that turns the flyout on or off places it again
    this.onResize = () => this.place()
    if (typeof ResizeObserver === "function") {
      this.observer = new ResizeObserver(this.onResize)
      this.observer.observe(this.menu)
      this.observer.observe(this.element)
    }
    FLYOUT.addEventListener("change", this.onResize)
  }

  disconnect() {
    if (!this.rail) return // the page rendered without the menu
    menus.delete(this)
    this.clearTimers()
    clearTimeout(this.slideTimer)
    this.observer?.disconnect()
    FLYOUT.removeEventListener("change", this.onResize)
    this.element.removeEventListener("focusin", this.onFocusIn)
    this.element.removeEventListener("focusout", this.onFocusOut)
    this.element.removeEventListener("keydown", this.onKey)
  }

  get isOpen() {
    return this.element.classList.contains("gs-flyout-menu-open")
  }

  // Every pointer event of the page lands here. The pointer coming onto the
  // rail opens the menu after the intent delay; leaving the rail and the menu
  // folds it after the grace period — unless it is back before then.
  pointerMoved(x, y) {
    const inside = this.pointerOn(x, y, this.isOpen)
    const was = this.pointerIn
    this.pointerIn = inside
    this.remember()
    if (inside === was) return
    this.clearTimers()
    if (inside) {
      if (!this.isOpen) this.openTimer = setTimeout(() => this.open(), OPEN_DELAY)
    } else if (this.isOpen) {
      this.closeTimer = setTimeout(() => this.settle(), CLOSE_DELAY)
    }
  }

  // The menu waited for this: a drag on its resize handle may take the pointer
  // out of it (settle)
  pointerReleased() {
    if (!this.waitingForDrag) return
    this.waitingForDrag = false
    if (!this.pointerIn && !this.focusInside()) this.close()
  }

  // The focus is leaving the rail and the menu for good
  onFocusOut(event) {
    if (!this.holds(event.relatedTarget)) this.settle()
  }

  onKey(event) {
    if (event.key !== "Escape" || !this.isOpen) return
    if (this.menu.contains(event.target)) this.selectedRailItem()?.focus()
    this.close()
  }

  // private

  // A page starts with the motion off (gs-flyout-menu-instant, for two
  // frames): a menu that is back at once is open from the first paint and the
  // highlights sit where the previous page's did; then the motion returns and
  // they glide into place.
  start(atOnce) {
    carriedOpen = false
    this.place()
    const glides = this.startHighlights(atOnce)
    this.element.classList.add("gs-flyout-menu-instant")
    // Also drops a stale open state of a page restored from Turbo's cache
    this.element.classList.toggle("gs-flyout-menu-open", atOnce)
    // A folded menu keeps its scroll position and a page starts at its top:
    // begin with the selected row in view (the manual's long contents)
    if (FLYOUT.matches) {
      this.menu.querySelector("nav.flyout-menu-tabs .selected-tab")
        ?.scrollIntoView({ block: "nearest" })
    }

    requestAnimationFrame(() => requestAnimationFrame(() => {
      if (!menus.has(this)) return
      this.element.classList.remove("gs-flyout-menu-instant")
      glides.forEach((el) => el.style.setProperty("--gs-slide-from", "0px"))
      if (this.cardGlides) this.menu.style.setProperty("--gs-card-slide-from", "0px")
      this.slideTimer = setTimeout(() => {
        glides.forEach((el) => el.style.removeProperty("--gs-slide-from"))
        this.menu.style.removeProperty("--gs-card-slide-from")
      }, SLIDE_MS + 50)
    }))
  }

  // Reads where the previous page's selected items sat and starts this page's
  // highlights there; returns the elements that glide
  startHighlights(atOnce) {
    const previous = Date.now() - visitStartedAt < VISIT_WINDOW ? readSlide() : {}
    const railItem = this.rail.querySelector(".gs-sidebar-link.is-selected")
    const navItem = this.menu.querySelector("nav.flyout-menu-tabs .selected-tab")
    const navIndex = navItem ? navsIn(this.menu).indexOf(navItem.closest("nav")) : -1
    // The menu's rows are keyed by the rail tile they sit under
    const navKey = railItem?.getAttribute("href")
    const glides = []
    this.cardGlides = false

    for (const el of [ railItem, navItem ]) el?.style.removeProperty("--gs-slide-from")
    this.menu.style.removeProperty("--gs-card-slide-from")
    // The rail glides on every page of the namespace ...
    if (railItem && previous.rail?.key === this.keyValue && Number.isFinite(previous.rail.top)) {
      const from = previous.rail.top - railItem.offsetTop
      if (from) { this.slide(railItem, from); glides.push(railItem) }
    }
    // ... the menu's row only when the menu is back at once: a menu that
    // opens on a later hover starts still ...
    if (atOnce && navItem && previous.nav?.key === navKey &&
        previous.nav.index === navIndex && Number.isFinite(previous.nav.top)) {
      const from = previous.nav.top - navItem.offsetTop
      if (from) { this.slide(navItem, from); glides.push(navItem) }
    }
    // ... and so does the card, from where the previous page's sat down to
    // the tile of this page, together with the rail's highlight
    if (atOnce && this.cardTop !== null && previous.card?.key === this.keyValue &&
        Number.isFinite(previous.card.top)) {
      const from = previous.card.top - this.cardTop
      if (from) {
        this.menu.style.setProperty("--gs-card-slide-from", `${from}px`)
        this.cardGlides = true
      }
    }
    writeSlide({
      rail: { key: this.keyValue, top: railItem?.offsetTop },
      nav: { key: navKey, index: navIndex, top: navItem?.offsetTop },
      card: { key: this.keyValue, top: this.cardTop }
    })
    return glides
  }

  // The card sits beside the selected rail tile, its first row level with
  // the tile, and is only as tall as its rows (shell.css: an auto height and
  // a max-height of the room its top leaves). A card whose rows would run
  // past the shell's bottom edge moves up as far as it takes; one taller than
  // the shell starts at the top and scrolls. The top is a custom property:
  // only the flyout rules read it, the in-flow menu keeps its place.
  place() {
    this.cardTop = null
    this.menu.style.removeProperty("--gs-flyout-top")
    if (!FLYOUT.matches || !this.menu.isConnected) return

    const tile = this.rail.querySelector(".gs-sidebar-link.is-selected")
    const scroller = this.menu.firstElementChild
    if (!tile || !scroller) return

    const shell = this.element.getBoundingClientRect()
    const card = this.menu.getBoundingClientRect()
    // The rows at their natural length: the scroller's content plus the card's chrome
    const rows = scroller.scrollHeight + this.menu.offsetHeight - scroller.offsetHeight
    // From the card's top edge to where its first row starts
    const lead = scroller.getBoundingClientRect().top - card.top + parseFloat(getComputedStyle(scroller).paddingTop)
    const beside = tile.getBoundingClientRect().top - shell.top - lead
    this.cardTop = Math.round(Math.max(CARD_MARGIN, Math.min(beside, shell.height - CARD_MARGIN - rows)))
    this.menu.style.setProperty("--gs-flyout-top", `${this.cardTop}px`)
  }

  slide(el, from) {
    el.style.setProperty("--gs-slide-from", `${from}px`)
  }

  // Whether a point lies on the rail — and on the menu too while the menu is
  // open, or is about to reopen at once
  pointerOn(x, y, withMenu) {
    const on = (el) => {
      const rect = el.getBoundingClientRect()
      return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom
    }
    return on(this.rail) || (withMenu && on(this.menu))
  }

  open() {
    this.clearTimers()
    this.element.classList.add("gs-flyout-menu-open")
    this.remember()
  }

  close() {
    this.clearTimers()
    this.element.classList.remove("gs-flyout-menu-open")
    // A folded menu is no part of the zone: take the pointer's last place again
    this.pointerIn = this.pointerOn(pointer.x, pointer.y, false)
    this.remember()
  }

  // Folds the menu unless the pointer or the focus still holds it
  settle() {
    if (this.pointerIn || this.focusInside()) return
    // A drag on the menu's resize handle may take the pointer out of the menu
    // while it lasts: the menu waits for the release (pointerReleased)
    if (document.body.classList.contains("sidebar-resizing")) {
      this.waitingForDrag = true
      return
    }
    this.close()
  }

  clearTimers() {
    clearTimeout(this.openTimer)
    clearTimeout(this.closeTimer)
  }

  // What the menu of the next page needs to know
  remember() {
    carriedOpen = this.isOpen && this.pointerIn
  }

  holds(node) {
    return node instanceof Element && (this.rail.contains(node) || this.menu.contains(node))
  }

  focusInside() {
    return this.holds(document.activeElement)
  }

  selectedRailItem() {
    return this.rail.querySelector(".gs-sidebar-link.is-selected") ||
      this.rail.querySelector(".gs-sidebar-link")
  }
}

function navsIn(menu) {
  return Array.from(menu.querySelectorAll("nav.flyout-menu-tabs"))
}

function readSlide() {
  try {
    return JSON.parse(sessionStorage.getItem(STORAGE_KEY)) || {}
  } catch {
    return {}
  }
}

function writeSlide(state) {
  try {
    sessionStorage.setItem(STORAGE_KEY, JSON.stringify(state))
  } catch {
    // Storage full or blocked: the next page starts still
  }
}
