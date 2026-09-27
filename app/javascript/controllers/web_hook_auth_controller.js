import { Controller } from "@hotwired/stimulus"

// Shows each section whose data-types lists the selected auth type. Listens to
// the change event the select-dropdown controller dispatches on its hidden input.
export default class extends Controller {
  static targets = ["section"]

  toggle(event) {
    const type = event.target.value
    this.sectionTargets.forEach((el) => {
      el.classList.toggle("hidden", !el.dataset.types.split(" ").includes(type))
    })
  }
}
