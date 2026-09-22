import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Approve / request changes / reset buttons for the current user's own
// reviewer slot on a pull request (see _review_bar.html.erb).
export default class extends Controller {
  static values = {
    acceptUrl: String,
    rejectUrl: String,
    resetUrl: String,
    dismissUrl: String,
    targetId: Number
  }

  accept(event)  { this.#post(this.acceptUrlValue, event) }
  reject(event)  { this.#post(this.rejectUrlValue, event) }
  reset(event)   { this.#post(this.resetUrlValue, event, { target_id: this.targetIdValue }) }
  dismiss(event) { this.#post(this.dismissUrlValue, event, { target_id: this.targetIdValue }) }

  async #post(url, event, extra = {}) {
    const button = event.currentTarget
    button.disabled = true

    const body = new FormData()
    Object.entries(extra).forEach(([k, v]) => body.append(k, v))

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.status === false) {
        showFlash("alert", data.message || "Action failed.")
        button.disabled = false
        return
      }

      window.location.reload()
    } catch {
      showFlash("alert", "Action failed.")
      button.disabled = false
    }
  }
}
