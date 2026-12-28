import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline "Reply..." box under a resolved/unresolved diff comment thread
// (see _thread_reply_form.html.erb). Posts to the same comments#create
// endpoint used elsewhere, with render_html=1 so the response includes a
// pre-rendered note fragment we can insert right above this form — no full
// page reload needed.
export default class extends Controller {
  static targets = ["input", "actions"]
  static values = { url: String, targetId: Number, replyId: Number, postFailedMessage: String }

  autoResize() {
    const el = this.inputTarget
    el.style.height = "auto"
    el.style.height = `${el.scrollHeight}px`
  }

  expand() {
    this.actionsTarget.classList.remove("hidden")
  }

  cancel() {
    this.inputTarget.value = ""
    this.inputTarget.style.height = "auto"
    this.actionsTarget.classList.add("hidden")
  }

  async submit() {
    const value = this.inputTarget.value.trim()
    if (!value) return

    const body = new FormData()
    body.append("comment[body]", value)
    body.append("comment[target_id]", this.targetIdValue)
    body.append("comment[target_type]", "PullRequest")
    body.append("comment[reply_id]", this.replyIdValue)
    body.append("render_html", "1")

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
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

      if (data.note_html) {
        this.element.insertAdjacentHTML("beforebegin", data.note_html)
      }
      this.cancel()
    } catch {
      showFlash("alert", this.postFailedMessageValue)
    }
  }
}
