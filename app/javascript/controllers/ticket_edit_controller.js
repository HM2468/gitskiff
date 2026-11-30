import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

const PENDING_FLASH_KEY = "gs-ticket-edit-pending-flash"

// Inline title/description editing on the ticket / pull request show page:
// the shared edit pencil (shared/edit_btn) swaps the view block for its
// editable counterpart.
//   - Title: clicking outside the field (or pressing Enter) saves it via a
//     PUT and reloads to pick up any server-side rendering (markdown);
//     Escape cancels.
//   - Description: explicit Save/Cancel buttons instead of outside-click,
//     since the markdown editor's toolbar/preview tab clicks land outside
//     the field too and shouldn't be mistaken for "click away to save".
// Each field saves independently. The `param` value sets the form param
// prefix (e.g. "ticket" or "pull_request") and the HTTP method.
export default class extends Controller {
  static targets = [
    "titleView", "titleEdit", "descriptionView", "descriptionEdit"
  ]
  static values = {
    url: String,
    param: { type: String, default: "ticket" },
    method: { type: String, default: "put" },
    // model attribute that stores the description (ticket: description, PR: body)
    descriptionField: { type: String, default: "description" }
  }

  connect() {
    this._outsideClick = this._outsideClick.bind(this)

    const pending = sessionStorage.getItem(PENDING_FLASH_KEY)
    if (pending) {
      sessionStorage.removeItem(PENDING_FLASH_KEY)
      showFlash("notice", pending)
    }
  }

  disconnect() {
    document.removeEventListener("click", this._outsideClick, true)
  }

  editTitle() {
    if (this._active) return
    this._active = "title"
    this.titleViewTarget.classList.add("hidden")
    this.titleEditTarget.classList.remove("hidden")
    const input = this.titleEditTarget.querySelector("input, textarea")
    input.focus()
    input.select()
    this.autoResize()
    document.addEventListener("click", this._outsideClick, true)
  }

  // Fits the title textarea to its content — the ticket and PR pages use one
  // so a long title wraps instead of clipping; a no-op where the editor is
  // still a single-line input (the web hook page)
  autoResize() {
    const el = this.titleEditTarget.querySelector("textarea")
    if (!el) return
    el.style.height = "auto"
    el.style.height = `${el.scrollHeight}px`
  }

  // Enter inside the title textarea saves instead of inserting a newline.
  // An Enter that confirms an IME candidate (isComposing) is left alone
  submitTitle(event) {
    if (this._active !== "title" || event.isComposing) return
    event.preventDefault()
    this._saveTitle()
  }

  editDescription() {
    if (this._active) return
    this._active = "description"
    this.descriptionViewTarget.classList.add("hidden")
    this.descriptionEditTarget.classList.remove("hidden")
  }

  cancelTitle() {
    this._closeTitle()
    this._deactivate()
  }

  async saveDescription() {
    const value = this.descriptionEditTarget.querySelector("textarea[data-markdown-editor-target='input']").value
    this._closeDescription()
    this._deactivate()
    await this._put({ [`${this.paramValue}[${this.descriptionFieldValue}]`]: value })
  }

  cancelDescription() {
    const editorEl = this.descriptionEditTarget.querySelector("[data-controller~='markdown-editor']")
    const editor = editorEl && this.application.getControllerForElementAndIdentifier(editorEl, "markdown-editor")
    editor?.setContent(editorEl.dataset.markdownEditorContentValue || "")

    this._closeDescription()
    this._deactivate()
  }

  _outsideClick(event) {
    if (this._active === "title" && !this.titleEditTarget.contains(event.target)) {
      this._saveTitle()
    }
  }

  async _saveTitle() {
    const value = this.titleEditTarget.querySelector("input, textarea").value
    this._closeTitle()
    this._deactivate()
    await this._put({ [`${this.paramValue}[title]`]: value })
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
    body.append("_method", this.methodValue)

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok) {
        showFlash("alert", data.error || "Failed to update ticket.")
        return
      }

      // The page reloads to pick up server-side rendering (markdown), which
      // clears any flash inserted now — stash the message and show it once
      // the fresh page has loaded instead.
      if (data.message) sessionStorage.setItem(PENDING_FLASH_KEY, data.message)
      window.location.reload()
    } catch {
      showFlash("alert", "Failed to update ticket.")
    }
  }
}
