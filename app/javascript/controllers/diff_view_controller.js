import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "unifiedView", "splitView", "unifiedCheck", "splitCheck"]
  static values  = { view: String }

  connect() {
    this.#applyView(this.viewValue || "unified", false)
  }

  togglePanel() {
    this.panelTarget.classList.toggle("hidden")
  }

  closePanel(e) {
    if (!this.element.contains(e.relatedTarget)) {
      this.panelTarget.classList.add("hidden")
    }
  }

  selectUnified() {
    this.#applyView("unified")
    this.panelTarget.classList.add("hidden")
  }

  selectSplit() {
    this.#applyView("split")
    this.panelTarget.classList.add("hidden")
  }

  #applyView(view, updateUrl = true) {
    this.viewValue = view
    const isUnified = view === "unified"

    this.unifiedViewTarget.classList.toggle("hidden", !isUnified)
    this.splitViewTarget.classList.toggle("hidden", isUnified)

    this.unifiedCheckTarget.classList.toggle("invisible", !isUnified)
    this.splitCheckTarget.classList.toggle("invisible", isUnified)

    if (updateUrl) {
      const url = new URL(window.location)
      url.searchParams.set("view", view)
      history.replaceState({}, "", url)
    }
  }
}
