import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["customRadio", "customSection", "rows", "row", "rowNumber", "template"]

  connect() {
    this.toggleCustom()
    this.reindexRows()
  }

  toggleCustom() {
    if (!this.hasCustomSectionTarget || !this.hasCustomRadioTarget) return

    this.customSectionTarget.classList.toggle("hidden", !this.customRadioTarget.checked)
  }

  addRow() {
    const fragment = this.templateTarget.content.cloneNode(true)
    this.rowsTarget.appendChild(fragment)
    this.customRadioTarget.checked = true
    this.toggleCustom()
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
