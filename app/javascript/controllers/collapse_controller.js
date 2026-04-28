import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel"]

  connect() {
    // Auto-open if the panel has server-side validation errors
    if (this.hasPanelTarget && this.panelTarget.dataset.hasErrors === "true") {
      this.panelTarget.classList.remove("hidden")
    }
  }

  toggle() {
    this.panelTarget.classList.toggle("hidden")
  }

  close() {
    this.panelTarget.classList.add("hidden")
  }
}
