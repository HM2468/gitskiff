import { Controller } from "@hotwired/stimulus"

// Shows the header name / value fields only when an auth type other than "none"
// is selected, plus the hint matching the selected type. Listens to the change
// event the select-dropdown controller dispatches on its hidden input.
export default class extends Controller {
  static targets = ["fields", "hint"]

  toggle(event) {
    const type = event.target.value
    this.fieldsTarget.classList.toggle("hidden", type === "none")
    this.hintTargets.forEach((el) => el.classList.toggle("hidden", el.dataset.type !== type))
  }
}
