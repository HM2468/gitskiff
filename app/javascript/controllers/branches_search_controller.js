import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "tabField", "clearBtn"]

  initialize() {
    this._timer = null
  }

  switchTab() {
    const hasValue = this.inputTarget.value.trim().length > 0
    this.tabFieldTarget.value = hasValue ? "all" : "overview"
    if (this.hasClearBtnTarget) {
      this.clearBtnTarget.classList.toggle("hidden", !hasValue)
    }
    // Auto-submit with debounce, same pattern as Switch branches live filter
    clearTimeout(this._timer)
    this._timer = setTimeout(() => this.element.requestSubmit(), 300)
  }

  clear() {
    clearTimeout(this._timer)
    this.inputTarget.value = ""
    this.tabFieldTarget.value = this.tabFieldTarget.defaultValue
    this.clearBtnTarget.classList.add("hidden")
    this.element.requestSubmit()
  }

  disconnect() {
    clearTimeout(this._timer)
  }
}
