import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Comment form on the pull request show page. Posts the markdown editor
// content to the comments endpoint, then reloads to re-render the timeline
// (conversation HTML is produced server-side by ConversationService).
export default class extends Controller {
  static targets = ["submit"]
  static values = { url: String, targetId: Number, postFailedMessage: String }

  connect() {
    this.refreshSubmitState()
  }

  // Enable the Comment button only when the editor has content.
  refreshSubmitState() {
    if (!this.hasSubmitTarget) return
    this.submitTarget.disabled = !this.#content()
    this.submitTarget.classList.toggle("opacity-50", this.submitTarget.disabled)
    this.submitTarget.classList.toggle("cursor-not-allowed", this.submitTarget.disabled)
  }

  #content() {
    const textarea = this.element.querySelector("textarea[data-markdown-editor-target='input']")
    return textarea?.value?.trim()
  }

  async submit(event) {
    event.preventDefault()
    const value = this.#content()
    if (!value) return

    const body = new FormData()
    body.append("comment[body]", value)
    body.append("comment[target_id]", this.targetIdValue)
    body.append("comment[target_type]", "PullRequest")

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.error) {
        showFlash(
          "alert",
          Array.isArray(data.error) ? data.error.join(", ") : data.error || this.postFailedMessageValue
        )
        return
      }

      window.location.reload()
    } catch {
      showFlash("alert", this.postFailedMessageValue)
    }
  }
}
