import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline sprint switcher on the ticket show page. Wraps the shared
// sprints-select dropdown: reacts to its change event and PUTs the new
// sprint_id (blank clears the assignment). Label/selection updates are
// handled by the shared controller.
export default class extends Controller {
  static values = { url: String, failedMessage: String }

  async select(event) {
    const sprintId = event.detail.id || ""

    const body = new FormData()
    body.append("ticket[sprint_id]", sprintId)
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      },
      body
    })

    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || this.failedMessageValue)
      return
    }

    showFlash("notice", data.message)
  }
}
