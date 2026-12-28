import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Saves one section of a webhook in place: the <form> it sits on is PATCHed as
// JSON and the result shown as a flash. Wire either
//   change->web-hook-save#autosave  (switches, checkboxes: save on every change)
//   submit->web-hook-save#submit    (multi-field sections with a Save button)
// A failed autosave of a checkbox flips it back, so the UI keeps matching the
// stored value.
export default class extends Controller {
  autosave(event) {
    this._save(event.target)
  }

  submit(event) {
    event.preventDefault()
    this._save(null)
  }

  async _save(changed) {
    const form = this.element
    try {
      const resp = await fetch(form.action, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body: new FormData(form),
      })
      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) throw new Error(data.error)

      // Secrets are never echoed back; clear what was typed once it is stored
      form.querySelectorAll("input[type='password']").forEach((input) => {
        input.value = ""
      })
      showFlash("notice", data.message)
    } catch (error) {
      if (changed?.type === "checkbox") changed.checked = !changed.checked
      showFlash("alert", error.message || form.dataset.errorMessage)
    }
  }
}
