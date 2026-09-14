import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  // Optional placeholder targets (e.g. an empty-state box, a list view, the button
  // that opened the panel) are toggled inversely to the panel so they never show
  // at the same time as it.
  static targets = ["panel", "placeholder"]

  connect() {
    // Auto-open if the panel has server-side validation errors
    if (this.hasPanelTarget && this.panelTarget.dataset.hasErrors === "true") {
      this.panelTarget.classList.remove("hidden")
      this.placeholderTargets.forEach((el) => el.classList.add("hidden"))
    }
  }

  toggle() {
    this.panelTarget.classList.toggle("hidden")
    const panelHidden = this.panelTarget.classList.contains("hidden")
    this.placeholderTargets.forEach((el) => el.classList.toggle("hidden", !panelHidden))
  }

  close() {
    this.panelTarget.classList.add("hidden")
    this.placeholderTargets.forEach((el) => el.classList.remove("hidden"))
  }
}
