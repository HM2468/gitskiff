import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "submit", "dialog", "visibilityDialog"]
  static values  = { expected: String }

  open() {
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  check() {
    this.submitTarget.disabled = this.inputTarget.value !== this.expectedValue
  }

  openVisibility() {
    this.visibilityDialogTarget.showModal()
  }

  closeVisibility() {
    this.visibilityDialogTarget.close()
  }
}
