import { Controller } from "@hotwired/stimulus"
import { sidebarTransition } from "controllers/sidebar_selection_controller"

// The flyout menu of a namespace shell (layouts/application,
// layouts/profile_settings) is a flyout of the icon rail, not a column of the
// layout: the pointer resting on a tile or below the last tile — or the focus reaching the rail or
// the menu — opens the menu, and it folds back once the pointer and the focus
// have both left them. It covers the content instead of pushing it, so a
// hover never reflows the page.
//
// Every tile of the rail has its own layout menu, a panel of the menu keyed
// like its tile (data-flyout-menu-scope; shared/_flyout_menu_panel). As a
// flyout the card shows the menu of the tile under the pointer, docked beside
// that tile with its title level with it — the tile's wording tooltip is
// dropped there (shell.css), the title carries it. Below the last tile the
// card returns to the page's own menu once the pointer has rested
// there; off the rail it keeps the menu it shows, the pointer being on its
// way to the card. Showing a tile's menu is not navigating: clicking the tile
// still opens its page. Only the pointer switches the menus — the focus keeps
// the page's own, so Tab from the rail reaches its rows.
//
//   <div class="gs-workspace" data-controller="flyout-menu sidebar-resize"
//        data-flyout-menu-key-value="team:acme">
//     <aside id="gs-namespace-sidebar" data-flyout-menu-target="rail">
//       <a class="gs-sidebar-link" data-flyout-menu-target="tile"
//          data-flyout-menu-scope="tickets">…</a>
//     </aside>
//     <aside id="gs-flyout-menu" data-flyout-menu-target="menu"
//            data-sidebar-resize-target="sidebar">
//       <div class="gs-flyout-menu-panel" data-flyout-menu-target="panel"
//            data-flyout-menu-scope="tickets" hidden>…</div>
//     </aside>
//     <div class="gs-workspace-content">…</div>
//   </div>
//
// The page's own menu is the panel the server left in the layout; the others
// are hidden until the pointer rests on their tile. modules/shell.css ("Flyout
// menu") draws the menu and its motion, and keeps it the in-flow column it
// always was without a fine pointer or below 768px — there the page's own
// menu is always visible and this controller only moves the highlight.
//
//   - hover intent: the menu opens OPEN_DELAY after the pointer reaches a tile
//     or the area below the last tile. Once open it stays while the pointer is
//     there, on the menu, or anywhere in the strip of tiles up to the menu (the
//     gaps between the tiles included), and folds CLOSE_DELAY after it leaves,
//     so a pointer slipping out never drops it. Only a tile or the area below
//     them opens a folded menu, so a pointer parked where the menu would appear
//     never summons it. A folding card keeps the menu it shows: it is never
//     swapped or moved while it fades;
//   - the focus counts as presence: focusing anything in the rail or the menu
//     opens it, it stays while the focus is inside, and Escape folds it and
//     returns the focus to the rail's selected item — unless a text field in
//     the menu has text, which keeps the first Escape for emptying it;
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
//   - as a flyout the menu is a card beside the tile whose menu it shows,
//     only as tall as its rows (place): it follows the tile, and moves up when
//     its rows would run past the shell's bottom edge.
const OPEN_DELAY = 80 // hover intent
const CLOSE_DELAY = 250 // grace after the pointer leaves
const REST_DELAY = 250 // the pointer resting below the last tile
// before the card returns to the page's own menu
const SLIDE_MS = 220 // the highlights' glide (modules/shell.css)
const VISIT_WINDOW = 10_000 // a glide only follows a Turbo visit of the last moments
const STORAGE_KEY = "gitskiff:flyout-menu-slide"
const CARD_MARGIN = 8 // the card's distance from the shell's top and bottom edges
// The shell.css media query that makes the menu a flyout (the in-flow menu of
// the other screens scrolls like any pane)
const FLYOUT = window.matchMedia("(hover: hover) and (pointer: fine) and (min-width: 768px)")

// The menu of the page follows the pointer from the document
const menus = new Set()
const pointer = { x: -1, y: -1, type: null }

// Whether the menu of the page just left was open under the pointer. The menu
// that connects in the same namespace consumes this snapshot after placing
// its panel so hit testing uses the destination menu’s actual bounds.
let carriedOpen = null
let clickedLink = null
const VISIT_KEY = "gitskiff:flyout-menu-visit"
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

document.addEventListener("turbo:visit", () => {
  visitStartedAt = Date.now()
})
document.addEventListener("turbo:before-render", () => {
  const menu = [...menus].find((menu) => !menu.preview)
  if (menu) carriedOpen = menu.isOpen && menu.pointerIn ? menu.keyValue : null
})

// A full document navigation loses the pointer coordinates. Carry them only
// to the same-tab destination the user clicked, once, within this namespace.
document.addEventListener("click", (event) => {
  const link = event.target.closest?.("a[href]")
  clickedLink =
    !event.metaKey &&
    !event.ctrlKey &&
    !event.shiftKey &&
    !event.altKey &&
    event.detail > 0 &&
    (!link?.target || link.target === "_self")
      ? link
      : null
})
window.addEventListener("pagehide", () => {
  const menu = [...menus].find((menu) => menu.pointerIn && menu.holds(clickedLink))
  if (!menu || !FLYOUT.matches) return
  try {
    sessionStorage.setItem(
      VISIT_KEY,
      JSON.stringify({
        url: clickedLink.href,
        key: menu.keyValue,
        open: menu.isOpen,
        x: pointer.x,
        y: pointer.y,
        time: Date.now(),
      })
    )
  } catch {
    /* Storage may be disabled. */
  }
})
try {
  const visit = JSON.parse(sessionStorage.getItem(VISIT_KEY))
  sessionStorage.removeItem(VISIT_KEY)
  if (visit?.url === location.href && Date.now() - visit.time < VISIT_WINDOW) {
    carriedOpen = visit.open ? visit.key : null
    Object.assign(pointer, { x: visit.x, y: visit.y, type: "mouse" })
  }
} catch {
  /* No saved visit. */
}

export default class extends Controller {
  static targets = ["rail", "menu", "tile", "panel"]
  static values = { key: String }

  connect() {
    if (!this.hasRailTarget || !this.hasMenuTarget) return

    this.rail = this.railTarget
    this.menu = this.menuTarget
    const { preview, distance, readyAt } = sidebarTransition(this.rail)
    this.preview = preview
    this.railReadyAt = readyAt
    // The page's own menu is the panel the server marked; the card starts out
    // showing it. (Not the one without `hidden`: a page restored from Turbo's
    // cache may have been left showing another tile's.)
    this.activePanel = this.panelTargets.find((panel) => panel.hasAttribute("data-flyout-menu-own")) || null
    this.shownPanel = null
    this.onFocusIn = (event) => {
      if (!this.holds(event.target)) return
      const panel = this.panelOf(event.target.closest("[data-flyout-menu-scope]"))
      if (panel && FLYOUT.matches) this.show(panel)
      this.open()
    }
    this.onFocusOut = this.onFocusOut.bind(this)
    this.onKey = this.onKey.bind(this)
    this.element.addEventListener("focusin", this.onFocusIn)
    this.element.addEventListener("focusout", this.onFocusOut)
    this.element.addEventListener("keydown", this.onKey)
    // A page refresh morphed in place (a broadcast, e.g. the inbox's) keeps
    // this controller, so it must keep what the controller wrote too: the open
    // class, which panel is hidden and the card's position. Morphed back to
    // the server's markup, an open menu folds under a resting pointer and
    // stays folded until the pointer leaves
    this.onMorph = (event) => {
      if (this.owns(event.target, event.detail.attributeName)) event.preventDefault()
    }
    this.element.addEventListener("turbo:before-morph-attribute", this.onMorph)
    menus.add(this)

    // The pointer is wherever its last event left it: on the rail, the menu is
    // due to open (at once when its predecessor was open, else after the
    // intent delay — a page reached by a click that landed before it opened)
    this.show(this.activePanel)
    const continuing = FLYOUT.matches && !preview && !distance && carriedOpen === this.keyValue
    if (continuing) this.element.classList.add("gs-flyout-menu-instant", "gs-flyout-menu-open")
    this.pointerIn = this.pointerOn(pointer.x, pointer.y, continuing)
    const atOnce = continuing && this.pointerIn
    this.start(atOnce)
    if (!preview && this.pointerIn && !atOnce) {
      this.openTimer = setTimeout(() => this.open(), OPEN_DELAY)
    }
    // The pointer may already rest on another tile of the rail (the page was
    // reached by the keyboard, or the pointer waited there): show its menu
    this.follow(pointer.x, pointer.y)

    // The card follows its rows: a menu widened or narrowed by its handle
    // (its rows wrap) or a shell that changes size places it again; a pointer
    // type or width that turns the flyout off returns the page's own menu
    this.onResize = () => (FLYOUT.matches ? this.place() : this.show(this.activePanel))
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
    this.element.removeEventListener("turbo:before-morph-attribute", this.onMorph)
  }

  get isOpen() {
    return this.element.classList.contains("gs-flyout-menu-open")
  }

  owns(element, attribute) {
    if (attribute === "class") return element === this.element
    if (attribute === "hidden") return this.panelTargets.includes(element)
    return attribute === "style" && element === this.menu
  }

  // Every pointer event of the page lands here. The pointer coming onto the
  // active hover area opens the menu after the intent delay; leaving it and the menu
  // folds it after the grace period — unless it is back before then.
  pointerMoved(x, y) {
    const inside = this.pointerOn(x, y, this.isOpen)
    const was = this.pointerIn
    this.pointerIn = inside
    // A change of zone cancels what was pending; then the pointer's place
    // says which menu the card shows.
    if (inside !== was) this.clearTimers()
    this.follow(x, y)
    if (inside === was) return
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
    // A text field in the menu (the Workspaces menu's search box) takes the
    // first Escape itself — it empties the field (search_box_controller); the
    // next one, in the empty field, folds the menu
    const field = event.target
    if (field instanceof HTMLInputElement && this.menu.contains(field) && field.value) return
    if (this.menu.contains(event.target)) this.selectedRailItem()?.focus()
    this.close()
  }

  // Which menu the card shows follows the pointer while it is on the rail:
  // the tile under it, or the page's own menu below the last tile.
  follow(x, y) {
    clearTimeout(this.restTimer)
    if (!FLYOUT.matches) return

    const panel = this.panelOf(this.tileAt(x, y))
    if (panel) {
      this.show(panel)
    } else if (this.belowLastTile(x, y) && this.shownPanel !== this.activePanel) {
      if (this.isOpen) {
        this.restTimer = setTimeout(() => this.show(this.activePanel), REST_DELAY)
      } else {
        this.show(this.activePanel)
      }
    }
  }

  // Shows one tile's menu: the only panel in the layout (the rows of the
  // others are out of the tab order), the card beside its tile
  show(panel) {
    if (panel === this.shownPanel) return
    this.shownPanel = panel
    for (const other of this.panelTargets) other.hidden = other !== panel
    this.place()
  }

  // The rail tile whose ground holds a point, if any
  tileAt(x, y) {
    if (x < 0) return null
    return this.tileTargets.find((tile) => within(tile, x, y)) || null
  }

  belowLastTile(x, y) {
    const lastTile = this.tileTargets.at(-1)
    return lastTile && within(this.rail, x, y) && y > lastTile.getBoundingClientRect().bottom
  }

  // A panel and its tile carry the same key
  panelOf(tile) {
    return this.panelTargets.find((panel) => panel.dataset.flyoutMenuScope === tile?.dataset.flyoutMenuScope) || null
  }

  tileOf(panel) {
    return this.tileTargets.find((tile) => tile.dataset.flyoutMenuScope === panel?.dataset.flyoutMenuScope) || null
  }

  // private

  // A page starts with the motion off (gs-flyout-menu-instant, for two
  // frames): a menu that is back at once is open from the first paint and the
  // highlights sit where the previous page's did; then the motion returns and
  // they glide into place.
  start(atOnce) {
    if (!this.preview) carriedOpen = null
    // Also drops a stale open state, and a stale panel, of a page restored
    // from Turbo's cache: the page's own menu is the one shown
    this.show(this.activePanel)
    const glides = this.startHighlights(atOnce)
    this.element.classList.add("gs-flyout-menu-instant")
    this.element.classList.toggle("gs-flyout-menu-open", atOnce)
    // A folded menu keeps its scroll position and a page starts at its top:
    // begin with the selected row in view (the manual's long contents)
    if (FLYOUT.matches) {
      this.activePanel?.querySelector("nav.flyout-menu-tabs .selected-tab")?.scrollIntoView({ block: "nearest" })
    }

    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        if (!menus.has(this)) return
        this.element.classList.remove("gs-flyout-menu-instant")
        glides.forEach((el) => el.style.setProperty("--gs-slide-from", "0px"))
        if (this.cardGlides) this.menu.style.setProperty("--gs-card-slide-from", "0px")
        this.slideTimer = setTimeout(() => {
          glides.forEach((el) => el.style.removeProperty("--gs-slide-from"))
          this.menu.style.removeProperty("--gs-card-slide-from")
        }, SLIDE_MS + 50)
      })
    )
  }

  // Reads where the previous page's selected items sat and starts this page's
  // highlights there; returns the elements that glide
  startHighlights(atOnce) {
    const previous = Date.now() - visitStartedAt < VISIT_WINDOW ? readSlide() : {}
    const railItem = this.rail.querySelector(".gs-sidebar-link.is-selected")
    // Only the page's own menu has a selected row
    const navItem = this.activePanel?.querySelector("nav.flyout-menu-tabs .selected-tab")
    const navIndex = navItem ? navsIn(this.activePanel).indexOf(navItem.closest("nav")) : -1
    // The menu's rows are keyed by the rail tile they sit under
    const navKey = railItem?.getAttribute("href")
    const glides = []
    this.cardGlides = false

    navItem?.style.removeProperty("--gs-slide-from")
    this.menu.style.removeProperty("--gs-card-slide-from")
    // A menu that opens on a later hover starts still.
    if (
      atOnce &&
      navItem &&
      previous.nav?.key === navKey &&
      previous.nav.index === navIndex &&
      Number.isFinite(previous.nav.top)
    ) {
      const from = previous.nav.top - navItem.offsetTop
      if (from) {
        this.slide(navItem, from)
        glides.push(navItem)
      }
    }
    // ... and so does the card, from where the previous page's sat down to
    // the tile of this page, together with the rail's highlight
    if (atOnce && this.cardTop !== null && previous.card?.key === this.keyValue && Number.isFinite(previous.card.top)) {
      const from = previous.card.top - this.cardTop
      if (from) {
        this.menu.style.setProperty("--gs-card-slide-from", `${from}px`)
        this.cardGlides = true
      }
    }
    if (!this.preview)
      writeSlide({
        nav: { key: navKey, index: navIndex, top: navItem?.offsetTop },
        card: { key: this.keyValue, top: this.cardTop },
      })
    return glides
  }

  // The card sits beside the tile whose menu it shows, the menu's title
  // level with the tile, and is only as tall as its rows (shell.css: an auto
  // height and a max-height of the room its top leaves). A card whose rows
  // would run past the shell's bottom edge moves up as far as it takes; one
  // taller than the shell starts at the top and scrolls. The top is a custom
  // property: only the flyout rules read it, the in-flow menu keeps its place.
  place() {
    this.cardTop = null
    this.menu.style.removeProperty("--gs-flyout-top")
    if (!FLYOUT.matches || !this.menu.isConnected) return

    const tile = this.tileOf(this.shownPanel)
    const scroller = this.shownPanel?.querySelector(".gs-flyout-menu-scroll")
    const title = this.shownPanel?.querySelector(".gs-flyout-menu-title")
    if (!tile || !scroller || !title) return

    const shell = this.element.getBoundingClientRect()
    const card = this.menu.getBoundingClientRect()
    const tileRect = tile.getBoundingClientRect()
    // The rows at their natural length: the scroller's content plus the card's chrome
    const rows = scroller.scrollHeight + this.menu.offsetHeight - scroller.offsetHeight
    // From the card's top edge to the title's middle
    const lead = title.getBoundingClientRect().top - card.top + title.offsetHeight / 2
    const beside = tileRect.top + tileRect.height / 2 - shell.top - lead
    this.cardTop = Math.round(Math.max(CARD_MARGIN, Math.min(beside, shell.height - CARD_MARGIN - rows)))
    this.menu.style.setProperty("--gs-flyout-top", `${this.cardTop}px`)
  }

  slide(el, from) {
    el.style.setProperty("--gs-slide-from", `${from}px`)
  }

  // Whether the pointer is where the menu opens (a tile, the area below the
  // last one) or, with holding, where an open menu stays: the card, and the
  // strip of tiles up to it, gaps included.
  pointerOn(x, y, holding) {
    return Boolean(
      this.tileAt(x, y) ||
        (this.activePanel && this.belowLastTile(x, y)) ||
        (holding && (within(this.menu, x, y) || this.besideTiles(x, y)))
    )
  }

  // From the first tile's top to the last one's bottom, left of the card
  besideTiles(x, y) {
    const first = this.tileTargets[0]
    if (!first || x < 0 || x >= this.menu.getBoundingClientRect().left) return false
    return y >= first.getBoundingClientRect().top && y < this.tileTargets.at(-1).getBoundingClientRect().bottom
  }

  open() {
    clearTimeout(this.openTimer)
    clearTimeout(this.closeTimer)
    if (this.preview) return
    const remaining = this.railReadyAt - performance.now()
    if (remaining > 0) {
      this.openTimer = setTimeout(() => {
        if (this.pointerIn || this.focusInside()) this.open()
      }, remaining)
      return
    }
    this.element.classList.add("gs-flyout-menu-open")
  }

  close() {
    this.clearTimers()
    this.element.classList.remove("gs-flyout-menu-open")
    // The card keeps its menu and place while it fades out; the next hover or
    // focus picks them. A folded menu holds nothing: take the pointer's last
    // place again
    this.pointerIn = this.pointerOn(pointer.x, pointer.y, false)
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
    clearTimeout(this.restTimer)
  }

  holds(node) {
    return (
      node instanceof Element &&
      (this.menu.contains(node) || (this.rail.contains(node) && !node.closest("[data-flyout-menu-tooltip-only]")))
    )
  }

  focusInside() {
    return this.holds(document.activeElement) && document.activeElement.matches(":focus-visible")
  }

  selectedRailItem() {
    return this.rail.querySelector(".gs-sidebar-link.is-selected") || this.rail.querySelector(".gs-sidebar-link")
  }
}

function navsIn(panel) {
  return Array.from(panel.querySelectorAll("nav.flyout-menu-tabs"))
}

// Whether a point lies within an element's box
function within(el, x, y) {
  if (!el || x < 0) return false
  const rect = el.getBoundingClientRect()
  return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom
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
