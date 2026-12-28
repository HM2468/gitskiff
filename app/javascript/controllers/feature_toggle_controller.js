import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Feature Toggles page: every switch saves on change and reports through the
// shared flash, naming the feature it changed (same pattern as Push Rules).
export default class extends Controller {
  static values = {
    url: String,
    enabledTemplate: String,
    disabledTemplate: String,
    failedTemplate: String,
  }

  async toggle(event) {
    const checkbox = event.target

    const body = new FormData()
    body.append(checkbox.name, checkbox.checked ? "1" : "0")
    body.append("_method", "patch")

    try {
      const resp = await fetch(this.urlValue, {
        method: "PATCH",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json()
      if (resp.ok) {
        const template = checkbox.checked ? this.enabledTemplateValue : this.disabledTemplateValue
        showFlash("notice", this._template(template, checkbox))
      } else {
        checkbox.checked = !checkbox.checked
        showFlash("alert", data.error || this.failedTemplateValue)
      }
    } catch {
      checkbox.checked = !checkbox.checked
      showFlash("alert", this.failedTemplateValue)
    }
  }

  _template(template, checkbox) {
    return template.replace("%{feature}", checkbox.closest("[data-feature-row]")?.dataset.featureName || "")
  }
}
