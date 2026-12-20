import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

export default class extends Controller {
  static values = {
    url: String,
    savedTemplate: String,
    enabledTemplate: String,
    disabledTemplate: String,
    networkErrorMessage: String
  }

  toggleSection(event) {
    const section = event.target.closest("[data-push-rules-section]")
    const panel = section?.querySelector("[data-push-rules-panel]")
    if (panel) panel.classList.toggle("hidden", !event.target.checked)

    if (!event.target.checked) {
      this.save(event)
      return
    }

    // Enabling only takes effect when the rule value is present;
    // otherwise wait for the input's change event to submit.
    if (this._panelFilled(section)) {
      this.save(event)
    } else {
      showFlash("info", this._template(this.enabledTemplateValue, section))
      panel?.querySelector("input")?.focus()
    }
  }

  async save(event) {
    const section = event.target.closest("[data-push-rules-section]")

    // An enabled rule without a value is meaningless — never submit it.
    const toggle = section.querySelector("input[type='checkbox']")
    if (toggle?.checked && !this._panelFilled(section)) {
      showFlash("info", this._template(this.enabledTemplateValue, section))
      return
    }

    const body = this._collectFormData()

    try {
      const resp = await fetch(this.urlValue, {
        method: "PATCH",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json()
      if (resp.ok) {
        showFlash("notice", this._flashMessage(section))
      } else {
        showFlash("alert", data.error)
      }
    } catch {
      showFlash("alert", this.networkErrorMessageValue)
    }
  }

  _panelFilled(section) {
    const panel = section?.querySelector("[data-push-rules-panel]")
    if (!panel) return true
    return [...panel.querySelectorAll("input[name^='push_config']")]
      .every(el => el.value.trim() !== "")
  }

  _flashMessage(section) {
    const toggle = section?.querySelector("input[type='checkbox']")
    return this._template(toggle?.checked ? this.savedTemplateValue : this.disabledTemplateValue, section)
  }

  _template(template, section) {
    return template.replace("%{rule}", section?.dataset.ruleName || "")
  }

  _collectFormData() {
    const form = new FormData()
    form.append("_method", "patch")
    this.element.querySelectorAll("input[name^='push_config']").forEach(el => {
      if (el.type === "checkbox") {
        form.append(el.name, el.checked ? "1" : "0")
      } else {
        form.append(el.name, el.value)
      }
    })
    return form
  }
}
