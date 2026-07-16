import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu", "list"]
  static values  = { url: String }

  connect() {
    this._loaded = false
    this._loading = false
    this._outsideClick = this._handleOutsideClick.bind(this)
    document.addEventListener("click", this._outsideClick)
  }

  disconnect() {
    document.removeEventListener("click", this._outsideClick)
  }

  async toggle(event) {
    event.stopPropagation()
    const menu = this.menuTarget
    if (menu.classList.contains("hidden")) {
      menu.classList.remove("hidden")
      if (!this._loaded && !this._loading) this._load()
    } else {
      menu.classList.add("hidden")
    }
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
      this.listTarget.innerHTML = data.html || data.namespaces.map(ns => this._item(ns)).join("")
      this._loaded = true
    } catch (error) {
      this.listTarget.innerHTML = '<div class="px-3 py-2 text-xs text-red-500">Failed to load namespaces.</div>'
      console.error(error)
    } finally {
      this._loading = false
    }
  }

  _item(ns) {
    const teamBadge = ns.kind === "team"
      ? `<span class="ml-auto text-xs text-gray-400 flex-shrink-0">team</span>`
      : ""
    return `
      <a href="${ns.dashboard}" class="flex items-center gap-2 px-3 py-2 text-sm text-gray-700 hover:bg-gray-50 rounded-md">
        <span class="flex-shrink-0">${ns.avatar}</span>
        <span class="truncate">${ns.name}</span>
        ${teamBadge}
      </a>`
  }

  _handleOutsideClick(e) {
    if (!this.element.contains(e.target)) {
      this.menuTarget.classList.add("hidden")
    }
  }
}
