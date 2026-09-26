import { Controller } from "@hotwired/stimulus"

// Inbox notification detail dialog: list rows load into the `inbox_detail`
// frame; the dialog opens once the frame has rendered.
export default class extends Controller {
  static targets = ["dialog", "frame"]

  open() {
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  // Drop the loaded src so reopening the same row fetches it again
  reset() {
    this.frameTarget.removeAttribute("src")
    this.frameTarget.innerHTML = ""
  }
}
