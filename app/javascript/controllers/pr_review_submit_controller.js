import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// GitHub-style "Finish your review" dialog (see _review_submit_dialog).
// Posts the summary comment + verdict to reviews#submit, then reloads so
// the timeline and review bar re-render server-side.
export default class extends Controller {
  static targets = ["dialog", "event", "submit"]
  static values = { url: String }

  #body() {
    return this.element.querySelector('textarea[name="review[body]"]')?.value?.trim() || ""
  }

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) this.dialogTarget.close()
  }

  async submit() {
    const event = this.eventTargets.find(r => r.checked)?.value || "comment"
    const body = new FormData()
    body.append("event", event)
    body.append("body", this.#body())

    this.submitTarget.disabled = true
    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.status === false) {
        showFlash("alert", data.message || "Failed to submit review.")
        this.submitTarget.disabled = false
        return
      }

      window.location.reload()
    } catch {
      showFlash("alert", "Failed to submit review.")
      this.submitTarget.disabled = false
    }
  }
}
