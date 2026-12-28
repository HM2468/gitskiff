import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// In-place editor for a single custom field on the ticket show page (the
// "Details" panel). Wraps whatever input the field renders as
// (teams/tickets/_custom_field_edit — text/textarea/number/select/checkbox/
// date picker); any `change` bubbling out of it (native for text/select/
// checkbox, dispatched by the shared date picker's flatpickr on date pick)
// triggers an immediate PUT of just this field's value, mirroring the
// inline state/assignee/collaborator pickers elsewhere on the page.
export default class extends Controller {
  static values = { url: String, fieldId: String, failedMessage: String }

  async save(event) {
    const input = event.target
    const body = new FormData()

    if (input.type === "checkbox") {
      body.append(`ticket_field_values[${this.fieldIdValue}]`, input.checked ? "true" : "false")
    } else if (input.multiple) {
      Array.from(input.selectedOptions).forEach((opt) =>
        body.append(`ticket_field_values[${this.fieldIdValue}][]`, opt.value)
      )
    } else {
      body.append(`ticket_field_values[${this.fieldIdValue}]`, input.value)
    }
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        Accept: "application/json",
      },
      body,
    })
    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || this.failedMessageValue)
      return
    }

    showFlash("notice", data.message)
  }
}
