import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "tabField", "clearBtn"]

  switchTab() {
    const hasValue = this.inputTarget.value.trim().length > 0
    this.tabFieldTarget.value = hasValue ? "all" : "overview"
    if (this.hasClearBtnTarget) {
      this.clearBtnTarget.classList.toggle("hidden", !hasValue)
    }
  }
}
