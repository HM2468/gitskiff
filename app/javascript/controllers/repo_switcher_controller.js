import { Controller } from "@hotwired/stimulus"

// Repository switcher of the repo header (layouts/_header): the caret opens a
// shared dropdown whose list is loaded once from the namespace's recently
// updated repositories, and the menu's search box narrows it on the server
// (name or path). The dropdown controller moves the menu under <body> in
// portal mode, which drops the Stimulus targets and actions of everything
// inside it, so the box and the list are cached and the box is wired by hand
// while it is still in place. The box itself is the shared one
// (search_box_controller): it debounces the typing and announces each query
// on its input as `search-box:search`.
export default class extends Controller {
  static targets = ["list", "search"]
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
    this._pending    = null   // { query, promise } of the request in flight

    this._onSearch  = (event) => this.show(event.detail.query)
    this._onKeydown = (event) => this.openFirst(event)
    this._searchEl.addEventListener("search-box:search", this._onSearch)
    this._searchEl.addEventListener("keydown", this._onKeydown)
  }

  disconnect() {
    this._request++
    this._searchEl.removeEventListener("search-box:search", this._onSearch)
    this._searchEl.removeEventListener("keydown", this._onKeydown)
  }

  // Opening the menu: a query left in the box is dropped (without searching,
  // so the recently updated list shows) and the caret goes to the box.
  load() {
    this._searchEl.dispatchEvent(new CustomEvent("search-box:reset", { bubbles: true }))
    this._searchEl.focus()
    this._showRecent()
  }

  // The box announced a query: the recent list comes back for an empty one,
  // a new one is fetched. A query whose results are on screen is not fetched
  // again.
  show(query) {
    if (query === "") return this._showRecent()
    if (query === this._shownQuery) return
    this._fetch(query)
  }

  // Enter opens the first match. The results on screen may lag behind the box
  // (the pause, a slow response), so the query is fetched first. An Enter
  // that only commits an IME composition is left to the input method.
  async openFirst(event) {
    if (event.isComposing || event.key !== "Enter") return
    const query = this._query()
    if (query === "") return
    event.preventDefault()

    if (query !== this._shownQuery) await this._fetch(query)
    if (query === this._shownQuery) this._listEl.querySelector("a")?.click()
  }

  // One request per query: an Enter while the list for the typed query is
  // still loading waits for that request instead of sending it again
  _fetch(query) {
    if (this._pending?.query === query) return this._pending.promise

    const promise = this._requestList(query).finally(() => {
      if (this._pending?.promise === promise) this._pending = null
    })
    this._pending = { query, promise }
    return promise
  }

  async _requestList(query) {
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

  // The recent list: from the cache once it has arrived — which also
  // supersedes a search still in flight — else fetched
  _showRecent() {
    if (this._recentHtml === null) return this._fetch("")

    this._request++
    this._pending = null
    this._render(this._recentHtml, "")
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
