import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "rows", "row", "rowNumber", "template"]

  connect() {
    this.reindexRows()
  }

  openModal() {
    this.dialogTarget.showModal()
  }

  closeModal() {
    this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) {
      this.closeModal()
    }
  }

  addRow() {
    const fragment = this.templateTarget.content.cloneNode(true)
    this.rowsTarget.appendChild(fragment)
    this.reindexRows()
  }

  removeRow(event) {
    event.currentTarget.closest("[data-team-ticket-priority-target~='row']")?.remove()
    this.reindexRows()
  }

  reindexRows() {
    this.rowTargets.forEach((row, index) => {
      const number = row.querySelector("[data-team-ticket-priority-target~='rowNumber']")
      if (number) number.textContent = index + 1

      row.querySelectorAll("[data-field]").forEach((input) => {
        input.name = `priorities[${index}][${input.dataset.field}]`
      })
    })
  }
}
