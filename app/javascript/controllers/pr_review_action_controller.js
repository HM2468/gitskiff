import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// "Dismiss review" button in the reviewer sidebar list: withdraws a standing
// verdict — the reviewer's own, or anyone's for a repo admin — by appending a
// dismissed review. Approve / request changes go through the Submit review
// dialog (_review_submit_dialog.html.erb).
export default class extends Controller {
  static values = {
    dismissUrl: String,
    targetId: Number,
    failedMessage: String,
  }

  dismiss(event) {
    this.#post(this.dismissUrlValue, event, { target_id: this.targetIdValue })
  }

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
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.status === false) {
        showFlash("alert", data.message || this.failedMessageValue)
        button.disabled = false
        return
      }

      window.location.reload()
    } catch {
      showFlash("alert", this.failedMessageValue)
      button.disabled = false
    }
  }
}
