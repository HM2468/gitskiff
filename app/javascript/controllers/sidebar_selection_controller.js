import { Controller } from "@hotwired/stimulus"

const STORAGE_KEY = "gitskiff:sidebar-selection"
const VISIT_WINDOW = 10_000
const transitions = new WeakMap()

export function sidebarTransition(rail) {
  if (transitions.has(rail)) return transitions.get(rail)

  const selected = rail.querySelector(".gs-sidebar-link.is-selected")
  const preview = document.documentElement.hasAttribute("data-turbo-preview")
  let distance = 0
  let duration = 0
  try {
    const previous = JSON.parse(sessionStorage.getItem(STORAGE_KEY))
    if (!preview) sessionStorage.removeItem(STORAGE_KEY)
    if (
      selected &&
      Number.isFinite(previous?.top) &&
      previous.key === rail.dataset.sidebarSelectionKeyValue &&
      Date.now() - previous.time < VISIT_WINDOW
    ) {
      distance = previous.top - selected.offsetTop
    }
  } catch {
    /* Storage may be disabled. */
  }
  if (distance && !window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    const style = getComputedStyle(rail)
    duration =
      parseFloat(style.getPropertyValue("--gs-rail-slide-duration")) +
      parseFloat(style.getPropertyValue("--gs-rail-slide-delay"))
  }
  const transition = { selected, preview, distance, duration, readyAt: performance.now() + duration }
  transitions.set(rail, transition)
  return transition
}

export default class extends Controller {
  static values = { key: String }

  connect() {
    const { selected, preview, distance, duration } = sidebarTransition(this.element)
    this.selected = selected
    this.preview = preview
    window.addEventListener("pagehide", this.remember)
    document.addEventListener("turbo:before-render", this.remember)
    if (!this.selected) return

    this.selected.classList.remove("gs-sidebar-selection-moving", "gs-sidebar-selection-preview")
    this.selected.style.removeProperty("--gs-rail-slide-from")
    if (!duration) return

    this.selected.style.setProperty("--gs-rail-slide-from", `${distance}px`)
    this.selected.classList.add(preview ? "gs-sidebar-selection-preview" : "gs-sidebar-selection-moving")
  }

  disconnect() {
    window.removeEventListener("pagehide", this.remember)
    document.removeEventListener("turbo:before-render", this.remember)
  }

  remember = () => {
    if (!this.selected || this.preview) return
    try {
      sessionStorage.setItem(
        STORAGE_KEY,
        JSON.stringify({
          key: this.keyValue,
          top: this.selected.offsetTop,
          time: Date.now(),
        })
      )
    } catch {
      /* Storage may be disabled. */
    }
  }
}
