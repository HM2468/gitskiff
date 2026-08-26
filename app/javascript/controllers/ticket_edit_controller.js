import { Controller } from "@hotwired/stimulus"

// Click-to-edit title/description on the ticket show page. Clicking the
// view block swaps in its editable counterpart; clicking outside the field
// (or pressing Escape) saves it via a PUT and reloads to pick up any
// server-side rendering (markdown). Each field saves independently.
export default class extends Controller {
  static targets = [
    "titleView", "titleEdit", "descriptionView", "descriptionEdit"
  ]
  static values = { url: String }

  connect() {
    this._outsideClick = this._outsideClick.bind(this)
  }

  disconnect() {
    document.removeEventListener("click", this._outsideClick, true)
  }

  editTitle() {
    if (this._active) return
    this._active = "title"
    this.titleViewTarget.classList.add("hidden")
    this.titleEditTarget.classList.remove("hidden")
    const input = this.titleEditTarget.querySelector("input")
    input.focus()
    input.select()
    document.addEventListener("click", this._outsideClick, true)
  }

  editDescription() {
    if (this._active) return
    this._active = "description"
    this.descriptionViewTarget.classList.add("hidden")
    this.descriptionEditTarget.classList.remove("hidden")
    document.addEventListener("click", this._outsideClick, true)
  }

  cancelTitle() {
    this._closeTitle()
    this._deactivate()
  }

  _outsideClick(event) {
    if (this._active === "title" && !this.titleEditTarget.contains(event.target)) {
      this._saveTitle()
    } else if (this._active === "description" && !this.descriptionEditTarget.contains(event.target)) {
      this._saveDescription()
    }
  }

  async _saveTitle() {
    const value = this.titleEditTarget.querySelector("input").value
    this._closeTitle()
    this._deactivate()
    await this._put({ "ticket[title]": value })
  }

  async _saveDescription() {
    const value = this.descriptionEditTarget.querySelector("textarea[data-markdown-editor-target='input']").value
    this._closeDescription()
    this._deactivate()
    await this._put({ "ticket[description]": value })
  }

  _closeTitle() {
    this.titleViewTarget.classList.remove("hidden")
    this.titleEditTarget.classList.add("hidden")
  }

  _closeDescription() {
    this.descriptionViewTarget.classList.remove("hidden")
    this.descriptionEditTarget.classList.add("hidden")
  }

  _deactivate() {
    this._active = null
    document.removeEventListener("click", this._outsideClick, true)
  }

  async _put(fields) {
    const body = new FormData()
    Object.entries(fields).forEach(([ key, value ]) => body.append(key, value))
    body.append("_method", "put")

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })

      if (resp.ok) window.location.reload()
    } catch {
      // network error — leave the page as-is, nothing else to recover here
    }
  }
}
