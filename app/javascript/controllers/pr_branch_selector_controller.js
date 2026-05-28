import { Controller } from "@hotwired/stimulus"

// Wraps the base/compare ref-selectors on the new-PR page.
// When either branch changes, reload the page with updated ?base=&compare= params.
export default class extends Controller {
  static targets = ["base", "compare"]
  static values  = { url: String }  // base URL of the new-PR page (no query string)

  baseTargetConnected() { this._observe(this.baseTarget) }
  compareTargetConnected() { this._observe(this.compareTarget) }

  _observe(input) {
    input.addEventListener("change", () => this._navigate())
  }

  _navigate() {
    const base    = this.baseTarget.value
    const compare = this.compareTarget.value
    const url     = new URL(this.urlValue, location.href)
    url.searchParams.set("base",    base)
    url.searchParams.set("compare", compare)
    window.location.href = url.toString()
  }
}
