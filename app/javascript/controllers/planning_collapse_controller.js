import { Controller } from "@hotwired/stimulus"

// Reveals the initially-hidden overflow rows of a sprint block on the
// planning page. Rows stay direct children of the sortable container
// (a nested <details> wrapper would break sortablejs drops).
export default class extends Controller {
  expand(event) {
    this.element.querySelectorAll(".planning-row.hidden").forEach((row) => row.classList.remove("hidden"))
    event.currentTarget.remove()
  }
}
