import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["nameInput", "pathInput", "pathFeedback", "descInput", "descCount"]
  static values = { checkPathUrl: String }

  #debounceTimer = null

  syncPath(e) {
    if (this.pathInputTarget.dataset.touched === "true") return

    this.pathInputTarget.value = this.#slug(e.target.value)
    this.debouncedCheckPath()
  }

  markPathTouched() {
    this.pathInputTarget.dataset.touched = "true"
  }

  debouncedCheckPath() {
    clearTimeout(this.#debounceTimer)
    this.#debounceTimer = setTimeout(() => this.#checkPath(), 400)
  }

  async #checkPath() {
    const path = this.pathInputTarget.value.trim()
    const feedback = this.pathFeedbackTarget

    if (!path) {
      feedback.textContent = ""
      return
    }

    const url = new URL(this.checkPathUrlValue, window.location.origin)
    url.searchParams.set("ns", path)

    try {
      const res = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await res.json()
      feedback.textContent = data.message
      feedback.className = `text-xs mt-1 ${data.available ? "text-green-600" : "text-red-600"}`
    } catch {
      feedback.textContent = ""
    }
  }

  countDesc() {
    const len = this.descInputTarget.value.length
    this.descCountTarget.textContent = this.descCountTarget.textContent.replace(/^\d+/, len)
  }

  #slug(value) {
    return value
      .toLowerCase()
      .replace(/\s+/g, "-")
      .replace(/[^a-z0-9_-]/g, "")
  }

}
