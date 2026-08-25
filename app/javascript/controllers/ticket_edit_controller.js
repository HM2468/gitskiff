import { Controller } from "@hotwired/stimulus"

// Switches the ticket show page directly into an inline edit form (no
// dialog) — mirrors ticket_state_controller's inline-fetch pattern. "Edit"
// swaps the read-only title/description/custom-field blocks for their
// editable counterparts in place; "Save" PUTs the form and reloads to pick
// up any server-side rendering (markdown, field display values); "Cancel"
// swaps back without saving.
export default class extends Controller {
  static targets = [
    "viewControls", "editControls", "error", "saveBtn",
    "titleView", "titleEdit", "descriptionView", "descriptionEdit",
    "fieldView", "fieldEdit"
  ]
  static values = { url: String }

  edit() {
    this.hideError()
    this._toggle(true)
  }

  cancel() {
    this.hideError()
    this._toggle(false)
  }

  async save() {
    this.hideError()
    this.saveBtnTarget.disabled = true

    const body = new FormData()
    body.append("ticket[title]", this.titleEditTarget.querySelector("input").value)
    body.append("ticket[description]", this.descriptionEditTarget.querySelector("textarea[data-markdown-editor-target='input']").value)
    this.fieldEditTargets.forEach((el) => {
      el.querySelectorAll("input, select, textarea").forEach((field) => {
        if (field.type === "checkbox") {
          if (field.checked) body.append(field.name, field.value)
        } else if (field.multiple) {
          Array.from(field.selectedOptions).forEach((opt) => body.append(field.name, opt.value))
        } else {
          body.append(field.name, field.value)
        }
      })
    })
    body.append("_method", "put")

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
      if (!resp.ok) {
        this.showError(data.error || "Failed to save ticket.")
        return
      }

      window.location.reload()
    } catch {
      this.showError("Failed to save ticket.")
    } finally {
      this.saveBtnTarget.disabled = false
    }
  }

  _toggle(editing) {
    this.viewControlsTarget.classList.toggle("hidden", editing)
    this.editControlsTarget.classList.toggle("hidden", !editing)

    this.titleViewTarget.classList.toggle("hidden", editing)
    this.titleEditTarget.classList.toggle("hidden", !editing)
    this.descriptionViewTarget.classList.toggle("hidden", editing)
    this.descriptionEditTarget.classList.toggle("hidden", !editing)

    this.fieldViewTargets.forEach((el) => el.classList.toggle("hidden", editing))
    this.fieldEditTargets.forEach((el) => el.classList.toggle("hidden", !editing))
  }

  showError(message) {
    this.errorTarget.textContent = message
    this.errorTarget.classList.remove("hidden")
  }

  hideError() {
    this.errorTarget.classList.add("hidden")
    this.errorTarget.textContent = ""
  }
}
