import { Controller } from "@hotwired/stimulus"

// The one fold of the repository pages: the header, the repository navigation
// and whatever a page adds of its own (`bar` targets) leave and return together.
const COLLAPSE_AFTER = 32 // px scrolled down before the header folds
const PULL = 40 // px of a downward touch pull at the top
const FOLD_MS = 300 // the fold's transition in shell.css
const HOLD_STILL_MS = 450 // longer than the fold's transition
const COLLAPSED_CLASS = "gs-header-collapsed"
const SCROLLER = "[data-collapsing-header-target~='scroller']"
const FIELD = "input, textarea, select, [contenteditable], [role='textbox']"

export default class extends Controller {
  static targets = ["top", "bar"]
  static values = { global: Boolean }

  // Before connect: Stimulus announces the bar targets ahead of it
  initialize() {
    this.observer = new ResizeObserver((entries) => entries.forEach(({ target }) => this.measure(target)))
  }

  barTargetConnected(bar) {
    this.prepare(bar)
  }

  barTargetDisconnected(bar) {
    this.observer.unobserve(bar)
  }

  connect() {
    this.collapsed = false
    this.active = null // the pane whose scrolling collapsed the header
    this.lastTop = new WeakMap() // pane → its scrollTop at the previous scroll event
    this.touchY = null
    this.jumping = false // an anchor link is scrolling the pane
    this.navigation = document.getElementById("gs-repo-navigation")
    this.globalHeader = this.globalValue ? document.getElementById("gs-header") : null
    if (!this.navigation) return
    this.bars.forEach((bar) => this.prepare(bar))
    document.addEventListener("scroll", this.onScroll, { passive: true, capture: true })
    document.addEventListener("wheel", this.onWheel, { passive: true, capture: true })
    document.addEventListener("keydown", this.onKeydown)
    document.addEventListener("anchor:jump", this.onAnchorJump)
    document.addEventListener("touchstart", this.onTouchStart, { passive: true, capture: true })
    document.addEventListener("touchmove", this.onTouchMove, { passive: true, capture: true })
    document.addEventListener("touchend", this.onTouchEnd, { passive: true, capture: true })
    document.addEventListener("touchcancel", this.onTouchEnd, { passive: true, capture: true })
    document.addEventListener("turbo:frame-load", this.onFrameLoad)
    document.addEventListener("turbo:before-cache", this.onBeforeCache)
    this.setCollapsed(false)
  }

  disconnect() {
    this.observer.disconnect()
    cancelAnimationFrame(this.holdFrame)
    cancelAnimationFrame(this.unfoldFrame)
    clearTimeout(this.inertTimer)
    document.removeEventListener("scroll", this.onScroll, { capture: true })
    document.removeEventListener("wheel", this.onWheel, { capture: true })
    document.removeEventListener("keydown", this.onKeydown)
    document.removeEventListener("anchor:jump", this.onAnchorJump)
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
    const last = this.lastTop.get(pane) ?? 0
    this.lastTop.set(pane, top)
    if (this.collapsed || this.jumping) return
    const delta = top - last
    // Not downward, still at the top, or a jump rather than a reader's scroll
    if (delta <= 0 || top < COLLAPSE_AFTER || delta > pane.clientHeight) return
    this.setCollapsed(true, pane)
  }

  // The jump's scroll event is delivered with the next frame, ahead of the one
  // after it
  onAnchorJump = () => {
    this.jumping = true
    requestAnimationFrame(() => requestAnimationFrame(() => (this.jumping = false)))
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
    const y = event.touches[0].clientY
    if (!this.collapsed || !this.atTop() || this.consumedAbove(event.target) || y < this.touchY) {
      this.touchY = y
      return
    }
    if (y - this.touchY < PULL) return
    this.touchY = null // one pull, one decision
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
    for (const button of this.topTargets) button.hidden = !collapsed
    if (!collapsed) {
      const inert = this.bars.some((bar) => bar.hasAttribute("inert"))
      this.bars.forEach((bar) => bar.removeAttribute("inert"))
      // Two frames: the accessibility update runs in the first one
      if (now || !inert) this.element.classList.remove(COLLAPSED_CLASS)
      else
        this.unfoldFrame = requestAnimationFrame(() => {
          this.unfoldFrame = requestAnimationFrame(() => this.element.classList.remove(COLLAPSED_CLASS))
        })
      return
    }
    this.bars.forEach((bar) => this.measure(bar))
    this.element.classList.add(COLLAPSED_CLASS)
    this.inertTimer = setTimeout(() => this.bars.forEach((bar) => bar.setAttribute("inert", "")), FOLD_MS)
    // A menu portaled out of the header would stay on screen without it
    document.dispatchEvent(new CustomEvent("dropdown:close-all"))
    if (pane) this.holdStill(pane)
  }

  // Everything that folds, as one set
  get bars() {
    return [this.globalHeader, this.navigation, ...this.barTargets].filter(Boolean)
  }

  // Marked ahead of the first fold, so the transition is already in place
  prepare(bar) {
    bar.dataset.gsFold = ""
    this.observer.observe(bar)
  }

  // A bar folds by its own height, which wrapping changes
  measure(bar) {
    bar.style.setProperty("--gs-fold-height", `${bar.offsetHeight}px`)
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
      const before = pane.scrollTop
      pane.scrollTop += top - last
      if (pane.scrollTop !== before) {
        this.lastTop.set(pane, pane.scrollTop)
      }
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
}
