import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "tabField"]

  switchTab() {
    this.tabFieldTarget.value = this.inputTarget.value.trim() ? "all" : "overview"
  }
}
