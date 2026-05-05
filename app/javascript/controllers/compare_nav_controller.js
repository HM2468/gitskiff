import { Controller } from "@hotwired/stimulus"

// Handles file-tree → diff navigation on the compare page.
// When a file link is clicked: expand that diff block, collapse all others.
export default class extends Controller {
  navigate(event) {
    const anchor = event.currentTarget.getAttribute("href")?.slice(1)
    if (!anchor) return

    const target = document.getElementById(anchor)
    if (!target) return

    // Collapse all diff-file blocks except the target
    document.querySelectorAll(".diff-file-block").forEach(block => {
      const ctrl = this._diffFileCtrl(block)
      if (!ctrl) return
      if (block === target) {
        if (ctrl.collapsedValue) ctrl.toggle()
      } else {
        if (!ctrl.collapsedValue) ctrl.toggle()
      }
    })
  }

  _diffFileCtrl(el) {
    return this.application.getControllerForElementAndIdentifier(el, "diff-file")
  }
}
