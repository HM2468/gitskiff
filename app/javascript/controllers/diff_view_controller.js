import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "unifiedView", "splitView", "unifiedCheck", "splitCheck",
                    "fileTree", "sidebarPlaceholder", "sidebarFoldIcon", "sidebarUnfoldIcon", "sidebarTip"]
  static values  = { view: String, sidebarCollapsed: Boolean }

  connect() {
    if (this.hasUnifiedCheckTarget) {
      this.#applyView(this.viewValue || "unified", false)
    }
  }

  toggleSidebar() {
    if (!this.hasFileTreeTarget) return
    const collapsed = !this.sidebarCollapsedValue
    this.sidebarCollapsedValue = collapsed
    this.fileTreeTarget.classList.toggle("diff-file-tree--collapsed", collapsed)
    if (this.hasSidebarPlaceholderTarget) {
      this.sidebarPlaceholderTarget.classList.toggle("hidden", collapsed)
    }
    this.sidebarFoldIconTarget.classList.toggle("hidden", collapsed)
    this.sidebarUnfoldIconTarget.classList.toggle("hidden", !collapsed)
    const btn = this.sidebarFoldIconTarget.closest("button")
    if (this.hasSidebarTipTarget) {
      this.sidebarTipTarget.textContent = collapsed ? btn.dataset.expandTitle : btn.dataset.collapseTitle
    }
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

    this.unifiedViewTargets.forEach(el => el.classList.toggle("hidden", !isUnified))
    this.splitViewTargets.forEach(el => el.classList.toggle("hidden", isUnified))

    this.unifiedCheckTarget.classList.toggle("invisible", !isUnified)
    this.splitCheckTarget.classList.toggle("invisible", isUnified)

    if (updateUrl) {
      const url = new URL(window.location)
      url.searchParams.set("view", view)
      history.replaceState({}, "", url)
    }
  }
}
