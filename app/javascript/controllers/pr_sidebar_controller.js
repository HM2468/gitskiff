import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Auto-saves PR sidebar edits (reviewers / labels). Each editable field wraps
// a hidden input that fires `change`; we PATCH `pull_request[<field>]` to the
// update endpoint and reload so server-rendered state stays authoritative.
export default class extends Controller {
  static values = { url: String }

  async save(event) {
    const input = event.target
    const field = input.dataset.prSidebarField
    if (!field) return

    const body = new FormData()
    body.append(`pull_request[${field}]`, input.value)

    const resp = await fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
        "Accept": "application/json"
      },
      body
    })

    if (resp.ok) {
      window.location.reload()
    } else {
      const data = await resp.json().catch(() => ({}))
      showFlash("alert", data.error || resp.statusText)
    }
  }
}
