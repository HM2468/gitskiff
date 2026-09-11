import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String }

  connect() {
    this._original = this._snapshot()
  }

  toggleSection(event) {
    const section = event.target.closest("[data-push-rules-section]")
    const panel = section?.querySelector("[data-push-rules-panel]")
    if (panel) panel.classList.toggle("hidden", !event.target.checked)
    // Turning a rule off takes effect immediately; turning it on waits
    // for the per-section Save so the rule value is filled in first.
    if (!event.target.checked) this.save(event)
  }

  async save(event) {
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
      if (resp.ok) this._original = this._snapshot()
      this._showIndicator(event, resp.ok, resp.ok ? (data.message || "✓ Saved") : (data.error || "✗ Error"))
    } catch {
      this._showIndicator(event, false, "✗ Network error")
    }
  }

  cancel(event) {
    const section = event.target.closest("[data-push-rules-section]")
    section.querySelectorAll("input[name^='push_config']").forEach(el => {
      if (el.type === "checkbox") {
        el.checked = !!this._original[el.name]
      } else {
        el.value = this._original[el.name] ?? ""
      }
    })
    const toggle = section.querySelector("input[type='checkbox']")
    const panel = section.querySelector("[data-push-rules-panel]")
    if (panel && toggle) panel.classList.toggle("hidden", !toggle.checked)
  }

  _snapshot() {
    const map = {}
    this.element.querySelectorAll("input[name^='push_config']").forEach(el => {
      map[el.name] = el.type === "checkbox" ? el.checked : el.value
    })
    return map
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

  _showIndicator(event, success, msg) {
    const section = event.target.closest("[data-push-rules-section]")
    const el = section?.querySelector("[data-push-rules-indicator]")
    if (!el) return
    el.textContent = msg
    el.className = `text-sm transition-opacity duration-300 ${success ? "text-green-600" : "text-red-500"}`
    el.style.opacity = "1"
    clearTimeout(el._timer)
    el._timer = setTimeout(() => { el.style.opacity = "0" }, 2500)
  }
}
