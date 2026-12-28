import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Saves a KB document (or a Redis-backed draft) from the markdown editor.
export default class extends Controller {
  static targets = ["editor", "saveBtn"]
  static values = { url: String, showUrl: String, lockVersion: Number, saveFailedMessage: String }

  save() {
    this._submit(false)
  }
  saveDraft() {
    this._submit(true)
  }

  async _submit(draft) {
    const content = this.editorTarget.querySelector("[data-markdown-editor-target='input']")?.value ?? ""

    if (this.hasSaveBtnTarget) this.saveBtnTarget.disabled = true
    try {
      const body = new FormData()
      body.append("content", content)
      body.append("_method", "put")
      if (!draft) body.append("lock_version", this.lockVersionValue)
      if (draft) body.append("draft", "1")

      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) {
        showFlash("alert", data.error || this.saveFailedMessageValue)
        return
      }
      showFlash("notice", data.message)
      if (!draft) {
        const frame = document.getElementById("kb_content")
        if (frame) frame.src = this.showUrlValue
      }
    } finally {
      if (this.hasSaveBtnTarget) this.saveBtnTarget.disabled = false
    }
  }
}
