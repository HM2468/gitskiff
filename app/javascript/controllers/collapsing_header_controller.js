import { Controller } from "@hotwired/stimulus"

// Collapsing header (the repository layout, on <body>): while a page's
// content is being read, the header bar and the code pages' ref bar give
// their rows back to the workspace. When a pane marked
// `data-collapsing-header-target="scroller"` (the content pane, the file
// list, the code view) scrolls down past COLLAPSE_AFTER, the body gets the
// collapsed class — shell.css pulls both bars away and the shell grows into
// their rows — and the header becomes inert. While that happens the pane's
// scroll follows its own top edge, so the lines being read stay where they
// are and only the chrome moves. Whatever the scroll direction after that,
// the bars stay folded: scrolling up only brings the pane back to its top.
// They return on any further upward scroll there — one wheel tick, a
// trackpad drag that is still going, an arrow / page-up / home key, a touch
// pull — or through the `top` target (the file view's back-to-top button),
// shown while collapsed, which jumps to the top as well.
//
// Not every scroll counts. The first scroll event of a pane (a #L anchor or
// a frame load jumping into the file) and a jump longer than the pane is tall
// only reset the baseline. A pane navigating in its frame expands the header
// again, like a page visit; so does the snapshot before caching
// (turbo:before-cache), and a new body always starts expanded.
//
// The folded header is inert, but toggling `inert` rebuilds the page's
// accessibility tree, which takes a hundred milliseconds on a page as large
// as a pull request's diff. That frame must not be one of the fold's, or the
// fold skips most of its course: the header becomes inert once it has folded
// away, and stops being inert a frame before it unfolds.
const COLLAPSE_AFTER = 32 // px scrolled down before the header folds
const PULL = 40 // px of a downward touch pull at the top
const FOLD_MS = 300 // the fold's transition in shell.css
const HOLD_STILL_MS = 450 // longer than the fold's transition
const COLLAPSED_CLASS = "gs-header-collapsed"
const SCROLLER = "[data-collapsing-header-target~='scroller']"
const FIELD = "input, textarea, select, [contenteditable], [role='textbox']"

export default class extends Controller {
  static targets = ["top"]

  connect() {
    this.collapsed = false
    this.active = null // the pane whose scrolling collapsed the header
    this.lastTop = new WeakMap() // pane → its scrollTop at the previous scroll event
    this.touchY = null
    this.header = document.getElementById("gs-header")
    if (!this.header) return
    // The header's height feeds the margin that pulls it away: the repository
    // tabs' row below xl comes and goes with the viewport
    this.observer = new ResizeObserver(() => this.measure())
    this.observer.observe(this.header)
    document.addEventListener("scroll", this.onScroll, { passive: true, capture: true })
    document.addEventListener("wheel", this.onWheel, { passive: true, capture: true })
    document.addEventListener("keydown", this.onKeydown)
    document.addEventListener("touchstart", this.onTouchStart, { passive: true, capture: true })
    document.addEventListener("touchmove", this.onTouchMove, { passive: true, capture: true })
    document.addEventListener("touchend", this.onTouchEnd, { passive: true, capture: true })
    document.addEventListener("touchcancel", this.onTouchEnd, { passive: true, capture: true })
    document.addEventListener("turbo:frame-load", this.onFrameLoad)
    document.addEventListener("turbo:before-cache", this.onBeforeCache)
    this.setCollapsed(false)
  }

  disconnect() {
    this.observer?.disconnect()
    cancelAnimationFrame(this.holdFrame)
    cancelAnimationFrame(this.unfoldFrame)
    clearTimeout(this.inertTimer)
    document.removeEventListener("scroll", this.onScroll, { capture: true })
    document.removeEventListener("wheel", this.onWheel, { capture: true })
    document.removeEventListener("keydown", this.onKeydown)
    document.removeEventListener("touchstart", this.onTouchStart, { capture: true })
    document.removeEventListener("touchmove", this.onTouchMove, { capture: true })
    document.removeEventListener("touchend", this.onTouchEnd, { capture: true })
    document.removeEventListener("touchcancel", this.onTouchEnd, { capture: true })
    document.removeEventListener("turbo:frame-load", this.onFrameLoad)
    document.removeEventListener("turbo:before-cache", this.onBeforeCache)
  }

  // The file view's back-to-top button
  toTop() {
    this.active?.scrollTo({ top: 0 })
    this.setCollapsed(false)
  }

  onScroll = (event) => {
    const pane = event.target
    if (!(pane instanceof Element) || !pane.matches(SCROLLER)) return
    const top = pane.scrollTop
    const last = this.lastTop.get(pane)
    this.lastTop.set(pane, top)
    if (last === undefined || this.collapsed) return
    const delta = top - last
    // Not downward, still at the top, or a jump rather than a reader's scroll
    if (delta <= 0 || top < COLLAPSE_AFTER || delta > pane.clientHeight) return
    this.setCollapsed(true, pane)
  }

  onWheel = (event) => {
    if (!this.collapsed || event.deltaY >= 0 || event.ctrlKey) return
    if (!this.atTop() || this.consumedAbove(event.target)) return
    this.setCollapsed(false)
  }

  onKeydown = (event) => {
    if (!this.collapsed) return
    const home = event.key === "Home"
    if (!home && event.key !== "ArrowUp" && event.key !== "PageUp") return
    if (event.target instanceof Element && event.target.closest(FIELD)) return
    // Home goes to the top by itself; the arrow keys scroll the pane first
    if (!home && !this.atTop()) return
    this.setCollapsed(false)
  }

  onTouchStart = (event) => {
    this.touchY = event.touches.length === 1 ? event.touches[0].clientY : null
  }

  onTouchMove = (event) => {
    if (this.touchY === null) return
    const pull = event.touches[0].clientY - this.touchY
    if (pull < PULL) return
    this.touchY = null // one pull, one decision
    if (!this.collapsed || !this.atTop() || this.consumedAbove(event.target)) return
    this.setCollapsed(false)
  }

  onTouchEnd = () => {
    this.touchY = null
  }

  onFrameLoad = (event) => {
    // A pane navigating in its frame (the file view loading another file) is
    // a new page; frames without a pane of their own are not
    if (event.target.querySelector?.(SCROLLER)) this.setCollapsed(false)
  }

  // The snapshot is taken right away: no frame to wait for
  onBeforeCache = () => this.setCollapsed(false, null, { now: true })

  setCollapsed(collapsed, pane, { now = false } = {}) {
    cancelAnimationFrame(this.holdFrame)
    cancelAnimationFrame(this.unfoldFrame)
    clearTimeout(this.inertTimer)
    if (pane) this.active = pane
    this.collapsed = collapsed
    if (this.hasTopTarget) this.topTarget.hidden = !collapsed
    if (!collapsed) {
      const inert = this.header.hasAttribute("inert")
      this.header.removeAttribute("inert")
      // Two frames: the accessibility update runs in the first one
      if (now || !inert) this.element.classList.remove(COLLAPSED_CLASS)
      else this.unfoldFrame = requestAnimationFrame(() => {
        this.unfoldFrame = requestAnimationFrame(() => this.element.classList.remove(COLLAPSED_CLASS))
      })
      return
    }
    this.measureRefBar()
    this.element.classList.add(COLLAPSED_CLASS)
    this.inertTimer = setTimeout(() => this.header.setAttribute("inert", ""), FOLD_MS)
    this.measure()
    // A menu portaled out of the header would stay on screen without it
    document.dispatchEvent(new CustomEvent("dropdown:close-all"))
    if (pane) this.holdStill(pane)
  }

  // The ref bar folds by its own height, which wrapping changes: measured
  // while it is still open
  measureRefBar() {
    const bar = document.querySelector(".gs-repo-bar")
    if (bar) document.documentElement.style.setProperty("--gs-repo-bar-height", `${bar.offsetHeight}px`)
  }

  // While the bars fold, the pane's top edge travels up with them; the scroll
  // follows that edge, so what is being read stays put on screen and only
  // the chrome moves. A pane close to its top gives what it has.
  holdStill(pane) {
    let last = pane.getBoundingClientRect().top
    let rest = 0 // frames in a row without movement
    const until = performance.now() + HOLD_STILL_MS
    const step = () => {
      const top = pane.getBoundingClientRect().top
      pane.scrollTop += top - last
      rest = top === last ? rest + 1 : 0
      last = top
      if (rest < 2 && performance.now() < until) this.holdFrame = requestAnimationFrame(step)
    }
    this.holdFrame = requestAnimationFrame(step)
  }

  atTop() {
    return !this.active || this.active.scrollTop <= 0
  }

  // Whether an upward scroll at `target` still belongs to a scrollable
  // element between it and the active pane (a nested list, the file tree):
  // that one scrolls first, and the pane at its top does not count
  consumedAbove(target) {
    for (let node = target; node instanceof Element && node !== this.element; node = node.parentElement) {
      if (node === this.active) return false
      const { overflowY } = getComputedStyle(node)
      if (/auto|scroll/.test(overflowY) && node.scrollHeight > node.clientHeight + 1 && node.scrollTop > 0) return true
    }
    return false
  }

  measure() {
    // The header's full height, border and the tabs row included
    document.documentElement.style.setProperty("--gs-header-height", `${this.header.getBoundingClientRect().height}px`)
  }
}
