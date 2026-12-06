import { Controller } from "@hotwired/stimulus"

// The one search box of the app (CLAUDE.md §19): type, pause, search. Every
// search box mounts it on the box's own element — the .search-box of a list
// page (shared/_search_form, shared/_search_box), the filter row of a dropdown
// menu, a picker's panel — with the text input as its `input` target and
// shared/_search_clear_btn as its optional `clear` target. The listeners sit
// on the box's element itself, so a box keeps working inside a menu the
// dropdown controller portals under <body> (Stimulus reconnects the
// controller after the move; a controller of the menu's parent cannot).
//
// What a box does, everywhere the same:
//   - typing searches 300 ms after the last keystroke; the same query is not
//     searched twice in a row (queries are trimmed);
//   - the query is announced on the input as `search-box:search`
//     (detail.query) for whatever shows the results — a list filtered in the
//     browser, a picker fetching JSON — and a box that submits a form
//     (data-search-box-submit-value="true", a GET form only) sends it too;
//   - Enter searches at once (a query already on screen is sent again, as a
//     refresh) and never submits a surrounding form implicitly; an Enter or
//     Escape that only commits an IME composition is left to the input method;
//   - the clear button, and Escape in a box with text, empty the box, search
//     again and keep the caret in it; Escape in an empty box is announced on
//     the input as `search-box:escape` for the menu or panel around it;
//   - page code that empties a box itself dispatches `search-box:reset` on
//     the input (with `bubbles: true`): the box clears without searching.
const SEARCH_DELAY = 300

export default class extends Controller {
  static targets = ["input", "clear"]
  static values  = { submit: { type: Boolean, default: false } }

  connect() {
    this._timer = null
    // A box reconnected after a move (a portaled menu opened) starts from
    // the text on screen
    this._searched = this.query()
    this.element.addEventListener("input", this._onInput)
    this.element.addEventListener("compositionend", this._onCompositionEnd)
    this.element.addEventListener("click", this._onClick)
    this.element.addEventListener("search-box:reset", this._onReset)
    this.element.addEventListener("keydown", this._onKeydown)
    if (this._submitForm()) this._submitForm().addEventListener("submit", this._onSubmit)
    this.sync()
  }

  disconnect() {
    clearTimeout(this._timer)
    this.element.removeEventListener("input", this._onInput)
    this.element.removeEventListener("compositionend", this._onCompositionEnd)
    this.element.removeEventListener("click", this._onClick)
    this.element.removeEventListener("search-box:reset", this._onReset)
    this.element.removeEventListener("keydown", this._onKeydown)
    this._submitForm()?.removeEventListener("submit", this._onSubmit)
  }

  // The clear button: empties the box, searches again with the empty query
  // and keeps the caret in the box
  clear() {
    clearTimeout(this._timer)
    this._timer = null
    this.inputTarget.value = ""
    this.sync()
    this._search("")
    this.inputTarget.focus()
  }

  // Empties the box without searching — for page code that resets a box and
  // shows its default content itself (search-box:reset, bubbling, on the input)
  reset() {
    clearTimeout(this._timer)
    this._timer = null
    this.inputTarget.value = ""
    this._searched = ""
    this.sync()
  }

  query() {
    return this.inputTarget.value.trim()
  }

  // The clear button is invisible while the box is empty (its place stays
  // reserved, so the box does not jump)
  sync() {
    if (this.hasClearTarget) this.clearTarget.classList.toggle("invisible", this.inputTarget.value.length === 0)
  }

  _onInput = (event) => {
    if (event.target !== this.inputTarget) return
    this.sync()
    if (event.isComposing) return
    clearTimeout(this._timer)
    const query = this.query()
    if (query === this._searched) return
    this._timer = setTimeout(() => { this._timer = null; this._search(query) }, SEARCH_DELAY)
  }

  // Safari fires the last input of a composition before compositionend,
  // while it still reads as composing — the end of a composition counts too
  _onCompositionEnd = (event) => {
    if (event.target === this.inputTarget) this._onInput({ target: this.inputTarget, isComposing: false })
  }

  _onClick = (event) => {
    const button = event.target.closest("[data-search-box-target~='clear']")
    if (button && this.element.contains(button)) {
      event.preventDefault()
      this.clear()
    }
  }

  _onReset = () => this.reset()

  // Listened on the box, so a listener a page wires on the input itself
  // (repo_switcher's Enter) runs first
  _onKeydown = (event) => {
    if (event.target !== this.inputTarget || event.isComposing || event.keyCode === 229) return

    if (event.key === "Enter") {
      event.preventDefault()
      clearTimeout(this._timer)
      this._timer = null
      const form  = this._submitForm()
      const query = this.query()
      // Enter sends the form again when the query on screen is the one in
      // the box — a refresh — and searches at once when it is not
      if (form && query === this._searched) return form.requestSubmit()
      this._search(query)
    } else if (event.key === "Escape") {
      if (this.inputTarget.value === "") {
        this.inputTarget.dispatchEvent(new CustomEvent("search-box:escape", { bubbles: true }))
      } else {
        // The Escape clears the box only: the dialog or page around it
        // keeps it for the next press
        event.preventDefault()
        event.stopPropagation()
        this.clear()
      }
    }
  }

  // A form sent by other means (a filter select, Enter elsewhere) carries
  // the box's text: it counts as searched, and nothing more is scheduled
  _onSubmit = (event) => {
    if (event.target !== this._submitForm()) return
    clearTimeout(this._timer)
    this._timer = null
    this._searched = this.query()
  }

  // Announces the query on the input for whatever shows the results, then
  // sends the form
  _search(query) {
    if (query === this._searched) return
    this._searched = query
    this.inputTarget.dispatchEvent(new CustomEvent("search-box:search", { bubbles: true, detail: { query } }))
    this._submitForm()?.requestSubmit()
  }

  // The GET form a box with submit="true" sends. A POST form is never a
  // search: a box inside a create form only announces its query.
  _submitForm() {
    const form = this.inputTarget.form
    return this.submitValue && form && form.method.toLowerCase() === "get" ? form : null
  }
}
