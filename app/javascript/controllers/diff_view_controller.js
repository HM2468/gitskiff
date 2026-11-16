import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "unifiedView", "splitView", "unifiedCheck", "splitCheck",
                    "fileTree", "sidebarPlaceholder", "sidebarFoldIcon", "sidebarUnfoldIcon", "sidebarTip"]
  static values  = { view: String, sidebarCollapsed: Boolean }

  connect() {
    if (this.hasUnifiedCheckTarget) {
      this.#applyView(this.viewValue || "unified", false)
    }
    // Focusout alone cannot close the settings panel: the controller root
    // spans the whole diff browser, so focus moving to another control
    // inside it kept the panel open, and some browsers never focus the
    // trigger button on click, so no focusout fires at all. Close it on
    // any pointerdown outside its wrapper and on Escape, like dropdowns.
    this._onPanelPointerDown = (e) => {
      if (this.hasPanelTarget && !this.panelTarget.parentElement.contains(e.target)) {
        this.#hidePanel()
      }
    }
    this._onPanelKeydown = (e) => {
      if (e.key === "Escape" && this.hasPanelTarget) this.#hidePanel()
    }
    document.addEventListener("pointerdown", this._onPanelPointerDown)
    document.addEventListener("keydown", this._onPanelKeydown)
  }

  disconnect() {
    document.removeEventListener("pointerdown", this._onPanelPointerDown)
    document.removeEventListener("keydown", this._onPanelKeydown)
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
    // Keep the panel only while focus stays inside the settings wrapper
    // (trigger button or panel items) — the wrapper is the panel's parent.
    // Anything else inside the diff browser root must close it.
    if (!this.panelTarget.parentElement.contains(e.relatedTarget)) {
      this.#hidePanel()
    }
  }

  selectUnified() {
    this.#applyView("unified")
    this.#hidePanel()
  }

  selectSplit() {
    this.#applyView("split")
    this.#hidePanel()
  }

  #hidePanel() {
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
