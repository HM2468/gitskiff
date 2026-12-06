import { Controller } from "@hotwired/stimulus"

// Repository switcher of the repo header (layouts/_header): the caret opens a
// shared dropdown whose list is loaded once from the namespace's recently
// updated repositories, and the search box narrows it on the server (name or
// path). The dropdown controller moves the menu under <body> in portal mode,
// which drops the Stimulus targets and actions of everything inside it, so
// the search box is cached and wired by hand while it is still in place.
const SEARCH_DELAY = 300

export default class extends Controller {
  static targets = ["list", "search", "trigger"]
  static values  = {
    url:            { type: String, default: "" },
    i18nNoResults:  { type: String, default: "" },
    i18nLoadFailed: { type: String, default: "" }
  }

  connect() {
    this._listEl     = this.listTarget
    this._searchEl   = this.searchTarget
    this._recentHtml = null   // the unfiltered list, shown again once the query is cleared
    this._shownQuery = null   // the query whose results are on screen
    this._request    = 0      // only the latest request may render
    this._timer      = null

    this._onInput   = () => this.search()
    this._onKeydown = (event) => this._keydown(event)
    this._searchEl.addEventListener("input", this._onInput)
    this._searchEl.addEventListener("keydown", this._onKeydown)
  }

  disconnect() {
    clearTimeout(this._timer)
    this._request++
    this._searchEl.removeEventListener("input", this._onInput)
    this._searchEl.removeEventListener("keydown", this._onKeydown)
  }

  // Opening the menu: the caret goes to the search box, a query left in it
  // is dropped so the recently updated list shows.
  load() {
    this._searchEl.value = ""
    this._searchEl.focus()
    this._showRecent()
  }

  // Typing filters the list on the server after a pause; clearing the box
  // brings the recent list back.
  search() {
    const query = this._query()
    if (query === "") return this._showRecent()

    clearTimeout(this._timer)
    if (query === this._shownQuery) return
    this._timer = setTimeout(() => { this._timer = null; this._fetch(query) }, SEARCH_DELAY)
  }

  // Enter opens the first match. The results on screen may lag behind the box
  // (the debounce, a slow response), so the query is fetched first. An Enter
  // that only commits an IME composition is left to the input method.
  async openFirst(event) {
    if (event.isComposing) return
    const query = this._query()
    if (query === "") return
    event.preventDefault()

    clearTimeout(this._timer)
    this._timer = null
    if (query !== this._shownQuery) await this._fetch(query)
    if (query === this._shownQuery) this._listEl.querySelector("a")?.click()
  }

  // Escape closes the menu (the shared dropdown controller's close-all
  // event) and hands the focus back to the caret
  close() {
    document.dispatchEvent(new CustomEvent("dropdown:close-all"))
    this.triggerTarget.focus()
  }

  async _fetch(query) {
    const url = new URL(this.urlValue, window.location.origin)
    if (query === "") url.searchParams.delete("q")
    else url.searchParams.set("q", query)
    const request = ++this._request

    try {
      const res = await fetch(url, {
        headers: { Accept: "application/json" },
        credentials: "same-origin",
      })
      if (!res.ok) throw new Error(res.statusText)

      const data = await res.json()
      if (request !== this._request) return
      if (typeof data.html !== "string") throw new Error("Repo dropdown HTML is missing")
      if (query === "") this._recentHtml = data.html
      this._render(data.html, query)
    } catch (error) {
      if (request !== this._request) return
      this._listEl.replaceChildren(this._message(this.i18nLoadFailedValue, "text-red-500"))
      console.error(error)
    }
  }

  _keydown(event) {
    if (event.isComposing) return
    if (event.key === "Enter") this.openFirst(event)
    else if (event.key === "Escape") this.close()
  }

  // The recent list: from the cache once it has arrived, else fetched — which
  // also supersedes a search still in flight
  _showRecent() {
    clearTimeout(this._timer)
    this._timer = null
    if (this._recentHtml !== null) this._render(this._recentHtml, "")
    else this._fetch("")
  }

  _render(html, query) {
    if (html === "") {
      this._listEl.replaceChildren(this._message(this.i18nNoResultsValue, "text-gray-400"))
    } else {
      this._listEl.innerHTML = html
    }
    this._listEl.scrollTop = 0
    this._shownQuery = query
  }

  _message(text, tone) {
    const div = document.createElement("div")
    div.className = `px-3 py-2 text-xs ${tone}`
    div.textContent = text
    return div
  }

  _query() {
    return this._searchEl.value.trim()
  }
}
