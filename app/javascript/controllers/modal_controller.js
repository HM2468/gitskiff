import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog"]
  static values  = { open: Boolean }

  // data-modal-open-value="true" reopens the dialog on render (e.g. after a
  // failed form submission)
  connect() {
    if (this.openValue) this.dialogTarget.showModal()
  }

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // Close when clicking the backdrop (outside the dialog box)
  backdropClose(event) {
    if (event.target === this.dialogTarget) {
      this.dialogTarget.close()
    }
  }
}
