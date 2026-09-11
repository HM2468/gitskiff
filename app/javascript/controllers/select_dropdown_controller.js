import { Controller } from "@hotwired/stimulus"

// Form-friendly dropdown select: pairs the shared `dropdown` controller
// (open/close) with a hidden input that carries the selected value.
// Usage: render via the ui_select_dropdown helper.
export default class extends Controller {
  static targets = ["input", "label", "option"]

  select(event) {
    const option = event.currentTarget
    this.inputTarget.value = option.dataset.value
    this.labelTarget.textContent = option.dataset.label
    this.optionTargets.forEach(el =>
      el.classList.toggle("selected", el === option))
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
    // Collapse the menu by toggling the shared dropdown trigger.
    this.element.querySelector("[data-action*='dropdown#toggle']")?.click()
  }
}
