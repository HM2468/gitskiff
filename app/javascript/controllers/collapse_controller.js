import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  // Optional placeholder target (e.g. an empty-state box) is toggled
  // inversely to the panel so the two never show at the same time.
  static targets = ["panel", "placeholder"]

  connect() {
    // Auto-open if the panel has server-side validation errors
    if (this.hasPanelTarget && this.panelTarget.dataset.hasErrors === "true") {
      this.panelTarget.classList.remove("hidden")
      if (this.hasPlaceholderTarget) this.placeholderTarget.classList.add("hidden")
    }
  }

  toggle() {
    this.panelTarget.classList.toggle("hidden")
    if (this.hasPlaceholderTarget) this.placeholderTarget.classList.toggle("hidden")
  }

  close() {
    this.panelTarget.classList.add("hidden")
    if (this.hasPlaceholderTarget) this.placeholderTarget.classList.remove("hidden")
  }
}
