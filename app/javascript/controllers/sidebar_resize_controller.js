// Drag-to-resize handle for file-tree sidebars. The width is clamped
// between min/max values (max also yields to half of the container so the
// content pane is never squeezed out) and persisted in localStorage, shared
// by the tree and blob pages (repo file tree) and by the diff pages
// (compare / commit file tree). Pull request diffs and the namespace flyout
// menu each use a separate storage key.
// Double-clicking the handle restores the default width.
//
// The sidebar target is the pane being resized. Optional sync targets are
// elements that must stay exactly as wide as the sidebar: the diff pages
// use a position:fixed sidebar whose static offset comes from a flow
// placeholder (plus alignment columns in the commit page header), so every
// width change has to hit them together. Inline width always overrides the
// CSS default (w-72 / w-96), and reset clears it back to that default.
import { Controller } from "@hotwired/stimulus"

const STORAGE_KEY = "gitskiff:repo-file-tree-width"

export default class extends Controller {
  static targets = ["sidebar", "sync"]

  static values = {
    min: { type: Number, default: 200 },
    max: { type: Number, default: 480 },
    storageKey: { type: String, default: STORAGE_KEY },
  }

  initialize() {
    this.resize = this.resize.bind(this)
    this.stop = this.stop.bind(this)
  }

  connect() {
    // A page may render without the sidebar (e.g. the knowledge base's
    // empty state) — nothing to restore then.
    if (!this.hasSidebarTarget) return
    const stored = Number(localStorage.getItem(this.storageKeyValue))
    if (stored >= this.minValue) {
      this.#apply(this.clamp(stored))
    }
  }

  disconnect() {
    this.removeListeners()
  }

  start(event) {
    if (event.button !== 0) return
    event.preventDefault()
    this.startX = event.clientX
    this.startWidth = this.sidebarTarget.getBoundingClientRect().width
    document.addEventListener("pointermove", this.resize)
    document.addEventListener("pointerup", this.stop)
    document.addEventListener("pointercancel", this.stop)
    document.body.classList.add("sidebar-resizing")
  }

  resize(event) {
    this.#apply(this.clamp(this.startWidth + event.clientX - this.startX))
  }

  stop() {
    this.removeListeners()
    const width = Math.round(this.sidebarTarget.getBoundingClientRect().width)
    if (width) localStorage.setItem(this.storageKeyValue, String(width))
  }

  // Double-click on the handle restores the default (CSS w-72 / w-96) width.
  reset() {
    localStorage.removeItem(this.storageKeyValue)
    this.sidebarTarget.style.width = ""
    this.syncTargets.forEach((el) => {
      el.style.width = ""
    })
  }

  // private

  removeListeners() {
    document.removeEventListener("pointermove", this.resize)
    document.removeEventListener("pointerup", this.stop)
    document.removeEventListener("pointercancel", this.stop)
    document.body.classList.remove("sidebar-resizing")
  }

  clamp(width) {
    // A panel can connect while hidden, before it has a measurable width.
    const availableWidth = this.element.clientWidth
    const max = availableWidth > 0 ? Math.min(this.maxValue, Math.floor(availableWidth / 2)) : this.maxValue
    return Math.round(Math.max(this.minValue, Math.min(max, width)))
  }

  #apply(width) {
    const px = `${width}px`
    this.sidebarTarget.style.width = px
    this.syncTargets.forEach((el) => {
      el.style.width = px
    })
  }
}
