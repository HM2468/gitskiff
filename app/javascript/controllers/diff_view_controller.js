import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "unifiedView",
    "splitView",
    "unifiedCheck",
    "splitCheck",
    "fileTree",
    "sidebarPlaceholder",
    "sidebarFoldIcon",
    "sidebarUnfoldIcon",
    "sidebarTip",
  ]
  static values = { view: String, sidebarCollapsed: Boolean }

  connect() {
    if (this.hasUnifiedCheckTarget) {
      this.#applyView(this.viewValue || "unified", false)
    }
  }

  unifiedViewTargetConnected(element) {
    element.classList.toggle("hidden", this.viewValue === "split")
  }

  splitViewTargetConnected(element) {
    element.classList.toggle("hidden", this.viewValue !== "split")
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

  selectUnified(event) {
    this.#applyView("unified")
    this.#closeMenu(event)
  }

  selectSplit(event) {
    this.#applyView("split")
    this.#closeMenu(event)
  }

  // The layout items live in a shared dropdown (data-controller="dropdown");
  // an item click lands inside that controller's element, so its outside-click
  // handler ignores it — close the menu here, like other item-select actions.
  #closeMenu(event) {
    event.target.closest(".dropdown-menu")?.classList.add("hidden")
  }

  #applyView(view, updateUrl = true) {
    this.viewValue = view
    const isUnified = view === "unified"

    this.unifiedViewTargets.forEach((el) => el.classList.toggle("hidden", !isUnified))
    this.splitViewTargets.forEach((el) => el.classList.toggle("hidden", isUnified))

    this.unifiedCheckTarget.closest(".dropdown-item").classList.toggle("selected", isUnified)
    this.splitCheckTarget.closest(".dropdown-item").classList.toggle("selected", !isUnified)
    this.unifiedCheckTarget.classList.toggle("invisible", !isUnified)
    this.splitCheckTarget.classList.toggle("invisible", isUnified)

    if (updateUrl) {
      const url = new URL(window.location)
      url.searchParams.set("view", view)
      history.replaceState({}, "", url)
    }
  }
}
