import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["list"]
  static values  = { url: String }

  connect() {
    // The shared dropdown controller moves the menu under <body> in portal
    // mode, so cache the list while it is still inside this controller.
    this._listEl = this.listTarget
    this._loaded = false
    this._loading = false
  }

  load() {
    if (!this._loaded && !this._loading) this._load()
  }

  async _load() {
    this._loading = true

    try {
      const res = await fetch(this.urlValue, {
        headers: { Accept: "application/json" },
        credentials: "same-origin",
      })
      if (!res.ok) throw new Error(res.statusText)

      const data = await res.json()
      if (typeof data.html !== "string") throw new Error("Namespace dropdown HTML is missing")
      this._listEl.innerHTML = data.html
      this._loaded = true
    } catch (error) {
      this._listEl.innerHTML = '<div class="px-3 py-2 text-xs text-red-500">Failed to load namespaces.</div>'
      console.error(error)
    } finally {
      this._loading = false
    }
  }

}
