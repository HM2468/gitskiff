import { Controller } from "@hotwired/stimulus"

// Shows a consistent RemixIcon clear action for filter search fields instead
// of relying on each browser's native search cancel control.
export default class extends Controller {
  static targets = ["input", "clear"]

  connect() {
    this.sync()
  }

  sync() {
    this.clearTarget.classList.toggle("hidden", this.inputTarget.value.length === 0)
  }

  clear() {
    this.inputTarget.value = ""
    this.sync()
    this.element.requestSubmit()
  }
}
