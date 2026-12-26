import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "submit", "dialog", "visibilityDialog",
                    "transferDialog", "transferInput", "transferSubmit",
                    "clearDialog", "clearInput", "clearSubmit",
                    "restoreDialog", "restoreInput", "restoreSubmit"]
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

  openRestore() {
    this.restoreDialogTarget.showModal()
  }

  closeRestore() {
    this.restoreDialogTarget.close()
  }

  checkRestore() {
    this.restoreSubmitTarget.disabled = this.restoreInputTarget.value !== this.expectedValue
  }

  openClear() {
    this.clearDialogTarget.showModal()
  }

  closeClear() {
    this.clearDialogTarget.close()
  }

  checkClear() {
    this.clearSubmitTarget.disabled = this.clearInputTarget.value !== this.expectedValue
  }
}
