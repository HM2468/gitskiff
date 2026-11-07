// Drag-to-resize handle for the repo file-tree sidebar. The width is
// clamped between min/max values (max also yields to half of the container
// so the content pane is never squeezed out) and persisted in localStorage,
// shared by the tree and blob pages. Double-clicking the handle restores
// the default width.
import { Controller } from "@hotwired/stimulus"

const STORAGE_KEY = "gitskiff:repo-file-tree-width"

export default class extends Controller {
  static targets = ["sidebar"]

  static values = {
    min: { type: Number, default: 200 },
    max: { type: Number, default: 480 },
    storageKey: { type: String, default: STORAGE_KEY }
  }

  initialize() {
    this.resize = this.resize.bind(this)
    this.stop = this.stop.bind(this)
  }

  connect() {
    const stored = Number(localStorage.getItem(this.storageKeyValue))
    if (stored >= this.minValue) {
      this.sidebarTarget.style.width = `${this.clamp(stored)}px`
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
    const width = this.startWidth + event.clientX - this.startX
    this.sidebarTarget.style.width = `${this.clamp(width)}px`
  }

  stop() {
    this.removeListeners()
    const width = Math.round(this.sidebarTarget.getBoundingClientRect().width)
    if (width) localStorage.setItem(this.storageKeyValue, String(width))
  }

  // Double-click on the handle restores the default (CSS w-72) width.
  reset() {
    localStorage.removeItem(this.storageKeyValue)
    this.sidebarTarget.style.width = ""
  }

  // private

  removeListeners() {
    document.removeEventListener("pointermove", this.resize)
    document.removeEventListener("pointerup", this.stop)
    document.removeEventListener("pointercancel", this.stop)
    document.body.classList.remove("sidebar-resizing")
  }

  clamp(width) {
    const max = Math.min(this.maxValue, Math.floor(this.element.clientWidth / 2))
    return Math.round(Math.max(this.minValue, Math.min(max, width)))
  }
}
