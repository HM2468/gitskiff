import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "submit", "dialog", "visibilityDialog",
                    "transferDialog", "transferInput", "transferSubmit"]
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

  openTransfer() {
    this.transferDialogTarget.showModal()
  }

  closeTransfer() {
    this.transferDialogTarget.close()
  }

  checkTransfer() {
    this.transferSubmitTarget.disabled = this.transferInputTarget.value !== this.expectedValue
  }
}
