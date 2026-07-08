import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "commitMessageToggle", "commitMessageSection",
    "emailSuffixToggle",   "emailSuffixSection",
    "fileSizeToggle",      "fileSizeSection",
    "indicator"
  ]
  static values = { url: String }

  toggleSection(event) {
    const toggle = event.target
    const sectionName = toggle.dataset.pushRulesTarget.replace("Toggle", "Section")
    const section = this[`${sectionName.charAt(0).toLowerCase()}${sectionName.slice(1)}Target`]
    if (section) section.classList.toggle("hidden", !toggle.checked)
  }

  async save() {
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
      this._showIndicator(resp.ok, resp.ok ? (data.message || "✓ Saved") : (data.error || "✗ Error"))
    } catch {
      this._showIndicator(false, "✗ Network error")
    }
  }

  _collectFormData() {
    const form = new FormData()
    form.append("_method", "patch")

    const checkboxNames = [
      "push_config[restrict_commit_message]",
      "push_config[restrict_author_email_suffix]",
      "push_config[require_author_email_registered]",
      "push_config[restrict_file_size]",
      "push_config[restrict_push_own_commit]",
      "push_config[except_manager]"
    ]
    checkboxNames.forEach(name => {
      const el = this.element.querySelector(`[name="${name}"]`)
      form.append(name, el?.checked ? "1" : "0")
    })

    const textNames = [
      "push_config[commit_message_regex]",
      "push_config[author_email_suffix]",
      "push_config[max_file_size]"
    ]
    textNames.forEach(name => {
      const el = this.element.querySelector(`[name="${name}"]`)
      if (el) form.append(name, el.value)
    })

    return form
  }

  _showIndicator(success, msg) {
    if (!this.hasIndicatorTarget) return
    const el = this.indicatorTarget
    el.textContent = msg
    el.className = `text-sm transition-opacity duration-300 ${success ? "text-green-600" : "text-red-500"}`
    el.style.opacity = "1"
    clearTimeout(el._timer)
    el._timer = setTimeout(() => { el.style.opacity = "0" }, 2500)
  }
}
