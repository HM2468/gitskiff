import { Controller } from "@hotwired/stimulus"

// Shows a consistent RemixIcon clear action for filter search fields instead
// of relying on each browser's native search cancel control.
//
// With `data-filter-search-autosubmit-value="true"` the form also submits
// itself shortly after the user stops typing (same debounce pattern as the
// branches live filter), so the list visibly reacts to the query without an
// explicit Enter. Wire the input to #search instead of #sync for that.
export default class extends Controller {
  static targets = ["input", "clear"]
  static values = { autosubmit: Boolean }

  connect() {
    this._timer = null
    this.sync()
  }

  disconnect() {
    clearTimeout(this._timer)
  }

  sync() {
    this.clearTarget.classList.toggle("hidden", this.inputTarget.value.length === 0)
  }

  search() {
    this.sync()
    if (!this.autosubmitValue) return

    clearTimeout(this._timer)
    this._timer = setTimeout(() => this.element.requestSubmit(), 300)
  }

  // A native submit (Enter key) already carries the value; cancel the pending
  // debounced submit so the form does not fire twice.
  stop() {
    clearTimeout(this._timer)
  }

  clear() {
    clearTimeout(this._timer)
    this.inputTarget.value = ""
    this.sync()
    this.element.requestSubmit()
  }
}
