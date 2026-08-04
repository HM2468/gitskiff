import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { urlTemplate: String }

  async toggle(event) {
    const checkbox = event.target
    const url = this.urlTemplateValue.replace(":id", checkbox.dataset.typeId)

    const body = new FormData()
    body.append("visible", checkbox.checked ? "1" : "0")
    body.append("_method", "put")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })

      this._showIndicator(checkbox, resp.ok)
      if (!resp.ok) checkbox.checked = !checkbox.checked
    } catch {
      checkbox.checked = !checkbox.checked
      this._showIndicator(checkbox, false)
    }
  }

  _showIndicator(checkbox, success) {
    const row = checkbox.closest("[data-feature-row]")
    if (!row) return
    const ind = row.querySelector("[data-indicator]")
    if (!ind) return
    ind.textContent = success ? "✓" : "✗"
    ind.className = `text-xs font-medium transition-opacity duration-300 ${success ? "text-green-600" : "text-red-500"}`
    ind.style.opacity = "1"
    clearTimeout(ind._timer)
    ind._timer = setTimeout(() => { ind.style.opacity = "0" }, 1800)
  }
}
