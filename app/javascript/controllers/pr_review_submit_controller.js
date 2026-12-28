import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// GitHub-style "Finish your review" dialog (see _review_submit_dialog).
// Posts the summary comment + verdict to reviews#submit for the head this
// page shows (headSha), then reloads so the timeline and review bar re-render
// server-side. If new commits arrived meanwhile the server answers 409 with
// the current head: the stale dialog asks to confirm, and confirming submits
// again for that head (which the server compares once more).
export default class extends Controller {
  static targets = ["dialog", "event", "submit", "staleDialog", "staleMessage", "staleCompare"]
  static values = { url: String, headSha: String, compareUrl: String, submitFailedMessage: String }

  #body() {
    return this.element.querySelector('textarea[name="review[body]"]')?.value?.trim() || ""
  }

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) this.dialogTarget.close()
  }

  backdropCloseStale(event) {
    if (event.target === this.staleDialogTarget) this.#closeStale()
  }

  submit() {
    this.#post(this.headShaValue)
  }

  confirmStale() {
    const headSha = this.staleHeadSha
    this.#closeStale()
    this.#post(headSha)
  }

  #closeStale() {
    this.staleDialogTarget.close()
    this.submitTarget.disabled = false
  }

  async #post(headSha) {
    const event = this.eventTargets.find((r) => r.checked)?.value || "comment"
    const body = new FormData()
    body.append("event", event)
    body.append("body", this.#body())
    body.append("head_sha", headSha)

    this.submitTarget.disabled = true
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

      if (resp.status === 409 && data.head_sha) {
        this.#askStale(headSha, data)
        return
      }
      if (!resp.ok || data.status === false) {
        showFlash("alert", data.message || this.submitFailedMessageValue)
        this.submitTarget.disabled = false
        return
      }

      window.location.reload()
    } catch {
      showFlash("alert", this.submitFailedMessageValue)
      this.submitTarget.disabled = false
    }
  }

  #askStale(reviewedSha, data) {
    this.staleHeadSha = data.head_sha
    this.staleMessageTarget.textContent = data.message
    this.staleCompareTarget.href = this.compareUrlValue
      .replace("__FROM__", reviewedSha)
      .replace("__TO__", data.head_sha)
    this.staleDialogTarget.showModal()
  }
}
