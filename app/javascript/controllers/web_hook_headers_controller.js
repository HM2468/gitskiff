import { Controller } from "@hotwired/stimulus"

// Add / remove rows of the webhook custom headers list
export default class extends Controller {
  static targets = ["list", "template", "row"]

  add() {
    this.listTarget.append(this.templateTarget.content.cloneNode(true))
    this.rowTargets.at(-1)?.querySelector("input")?.focus()
  }

  remove(event) {
    event.target.closest("[data-web-hook-headers-target='row']")?.remove()
  }
}
