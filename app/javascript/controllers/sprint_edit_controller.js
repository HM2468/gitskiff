import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

const PENDING_FLASH_KEY = "gs-sprint-edit-pending-flash"

// Inline editing on the sprint show page (the standalone edit page is
// gone). The description swaps to a textarea with explicit Save/Cancel.
// Plan dates are immediate-save slots built on the shared datepicker:
// each date is a fixed display span, clicking it opens the picker, and
// picking a date PATCHes it at once (sprint-edit#dateChanged). Both
// paths PATCH via fetch with Accept: application/json and reload to pick
// up server-side rendering; the flash is stashed in sessionStorage and
// replayed once the fresh page has loaded.
export default class extends Controller {
  static targets = ["descriptionView", "descriptionEdit"]
  static values = { url: String }

  connect() {
    const pending = sessionStorage.getItem(PENDING_FLASH_KEY)
    if (pending) {
      sessionStorage.removeItem(PENDING_FLASH_KEY)
      try {
        const { type, message } = JSON.parse(pending)
        showFlash(type, message)
      } catch { /* corrupt stash — nothing to replay */ }
    }
  }

  editDescription() {
    this.descriptionViewTarget.classList.add("hidden")
    this.descriptionEditTarget.classList.remove("hidden")
  }

  cancelDescription() {
    const textarea = this.descriptionEditTarget.querySelector("textarea")
    textarea.value = textarea.dataset.originalValue
    this._closeDescription()
  }

  async saveDescription() {
    const textarea = this.descriptionEditTarget.querySelector("textarea")
    const value = textarea.value
    this._closeDescription()
    await this._patch({ "sprint[description]": value })
  }

  // Wired to the shared datepicker's date-change event: the anchor input
  // carries both the field name (sprint[start_date] / sprint[end_date])
  // and the machine value the picker just wrote into it.
  async dateChanged(event) {
    const input = event.currentTarget.querySelector("input[data-datepicker-target='input']")
    if (input) await this._patch({ [input.name]: input.value })
  }

  _closeDescription() {
    this.descriptionViewTarget.classList.remove("hidden")
    this.descriptionEditTarget.classList.add("hidden")
  }

  async _patch(fields) {
    const body = new FormData()
    Object.entries(fields).forEach(([key, value]) => body.append(key, value))
    body.append("_method", "patch")

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json().catch(() => ({}))

      // Reload either way: on success to re-render, on failure to drop the
      // optimistic date the picker already shows. Either flash would be
      // wiped by the reload, so stash it and replay it on the fresh page.
      this._stashFlash(resp.ok ? "notice" : "alert", resp.ok ? data.message : data.error)
      window.location.reload()
    } catch {
      this._stashFlash("alert", "Failed to update sprint.")
      window.location.reload()
    }
  }

  _stashFlash(type, message) {
    if (message) sessionStorage.setItem(PENDING_FLASH_KEY, JSON.stringify({ type, message }))
  }
}
