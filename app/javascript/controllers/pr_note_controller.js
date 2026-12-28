import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { showFlash } from "flash"

// Edit / delete actions on a single PR conversation note (author-only,
// see _note_actions.html.erb). Edit swaps the rendered body for an inline
// textarea and PATCHes the comments endpoint; delete confirms via the
// custom Turbo confirm dialog, then removes the note — or the whole thread
// wrapper ([data-pr-note-thread]) when the root note is deleted, since the
// server cascades replies via dependent: :destroy.
export default class extends Controller {
  static targets = ["body", "form", "input"]
  static values = {
    url: String,
    root: Boolean,
    confirm: String,
    updateFailedMessage: String,
    deleteFailedMessage: String,
  }

  startEdit() {
    this.bodyTarget.classList.add("hidden")
    this.formTarget.classList.remove("hidden")
    this.autoResize()
    this.inputTarget.focus()
  }

  cancelEdit() {
    this.formTarget.classList.add("hidden")
    this.bodyTarget.classList.remove("hidden")
  }

  autoResize() {
    const el = this.inputTarget
    el.style.height = "auto"
    el.style.height = `${el.scrollHeight}px`
  }

  async save() {
    const value = this.inputTarget.value.trim()
    if (!value) return

    const body = new FormData()
    body.append("comment[body]", value)

    try {
      const resp = await fetch(this.urlValue, { method: "PATCH", headers: this.#headers(), body })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.error) {
        showFlash(
          "alert",
          Array.isArray(data.error) ? data.error.join(", ") : data.error || this.updateFailedMessageValue
        )
        return
      }

      this.bodyTarget.innerHTML = data.data?.note_html || ""
      this.cancelEdit()
    } catch {
      showFlash("alert", this.updateFailedMessageValue)
    }
  }

  async destroy() {
    if (!(await Turbo.config.forms.confirm(this.confirmValue))) return

    try {
      const resp = await fetch(this.urlValue, { method: "DELETE", headers: this.#headers() })
      if (!resp.ok) {
        showFlash("alert", this.deleteFailedMessageValue)
        return
      }

      const data = await resp.json().catch(() => ({}))
      if (data.comment_count != null) {
        const badge = document.getElementById("pr-conversation-count")
        if (badge) badge.textContent = data.comment_count
      }

      const removable = this.rootValue ? this.element.closest("[data-pr-note-thread]") || this.element : this.element
      removable.remove()
    } catch {
      showFlash("alert", this.deleteFailedMessageValue)
    }
  }

  #headers() {
    return {
      "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
      Accept: "application/json",
    }
  }
}
