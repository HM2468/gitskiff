import { Controller } from "@hotwired/stimulus"

// Namespace switcher of the header (layouts/_header): the caret opens a
// shared dropdown whose list — the user's namespace and teams — is loaded
// once from the server, and the menu's search box narrows it in the browser
// by name or path (each row carries data-search). The dropdown controller
// moves the menu under <body> in portal mode, which drops the Stimulus
// targets and actions of everything inside it, so the box and the list are
// cached and the box is wired by hand while it is still in place. The box
// itself is the shared one (search_box_controller): it debounces the typing
// and announces each query on its input as `search-box:search`.
export default class extends Controller {
  static targets = ["list", "search"]
  static values  = {
    url:           { type: String, default: "" },
    i18nNoResults: { type: String, default: "" },
    i18nLoadFailed: { type: String, default: "" }
  }

  connect() {
    this._listEl   = this.listTarget
    this._searchEl = this.searchTarget
    this._loaded   = false
    this._loading  = false
    this._emptyEl  = null   // the no-results line, added under the rows once they are loaded

    this._onSearch = (event) => this.filter(event.detail.query)
    this._searchEl.addEventListener("search-box:search", this._onSearch)
  }

  disconnect() {
    this._searchEl.removeEventListener("search-box:search", this._onSearch)
  }

  // Opening the menu: a query left in the box is dropped (without searching,
  // so the whole list shows), the caret goes to the box and the list is
  // loaded once.
  load() {
    this._searchEl.dispatchEvent(new CustomEvent("search-box:reset", { bubbles: true }))
    this._searchEl.focus()
    this.filter("")
    if (!this._loaded && !this._loading) this._load()
  }

  // Narrows the loaded list to the rows whose name or path contains the
  // query; an empty one shows every row again. A .dropdown-item is a flex
  // container, which the hidden attribute does not override, so the rows
  // are hidden with the hidden class.
  filter(query) {
    const needle = query.trim().toLocaleLowerCase()
    let shown = 0

    for (const row of this._listEl.querySelectorAll("[data-search]")) {
      const matches = needle === "" || row.dataset.search.toLocaleLowerCase().includes(needle)
      row.classList.toggle("hidden", !matches)
      if (matches) shown++
    }
    if (this._emptyEl) this._emptyEl.hidden = needle === "" || shown > 0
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

      this._emptyEl = document.createElement("div")
      this._emptyEl.className = "px-3 py-2 text-xs text-gray-400"
      this._emptyEl.textContent = this.i18nNoResultsValue
      this._emptyEl.hidden = true
      this._listEl.append(this._emptyEl)

      // A query typed while the list was loading narrows it now
      this.filter(this._searchEl.value)
    } catch (error) {
      this._listEl.innerHTML = `<div class="px-3 py-2 text-xs text-red-500">${this.i18nLoadFailedValue}</div>`
      console.error(error)
    } finally {
      this._loading = false
    }
  }
}
