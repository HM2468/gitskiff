import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

export default class extends Controller {
  static targets = ["deleteButton", "dialog", "form", "methodField", "modalTitle", "presetCard", "presetForm", "presetNameInput", "rows", "row", "rowNumber", "submitLabel", "template"]
  static values = {
    createUrl: String,
    defaultPresetName: String,
    editTitle: String,
    newTitle: String,
    saveLabel: String,
    updateLabel: String,
  }

  connect() {
    this.positionDialog = this.positionDialog.bind(this)
    this.handleDialogClose = this.handleDialogClose.bind(this)
    this.dialogTarget.addEventListener("close", this.handleDialogClose)
    this.reindexRows()
    this.defaultRows = this.rowsData()
  }

  disconnect() {
    this.dialogTarget.removeEventListener("close", this.handleDialogClose)
    this.removePositionListeners()
  }

  openNewModal() {
    this.prepareForm({
      action: this.createUrlValue,
      method: "post",
      presetName: this.defaultPresetNameValue,
      rows: this.defaultRows,
      title: this.newTitleValue,
      submitLabel: this.saveLabelValue,
    })
    this.openModal()
  }

  openEditModal(event) {
    const encodedPriorities = event.currentTarget.dataset.encodedPriorities || "%5B%5D"

    this.prepareForm({
      action: event.currentTarget.dataset.updateUrl,
      method: "put",
      presetName: event.currentTarget.dataset.presetName || this.defaultPresetNameValue,
      rows: JSON.parse(decodeURIComponent(encodedPriorities)),
      title: this.editTitleValue,
      submitLabel: this.updateLabelValue,
    })
    this.openModal()
  }

  openModal() {
    this.dialogTarget.showModal()
    this.positionDialog()
    this.addPositionListeners()
  }

  closeModal() {
    this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) {
      this.closeModal()
    }
  }

  handleDialogClose() {
    this.removePositionListeners()
  }

  addPositionListeners() {
    window.addEventListener("resize", this.positionDialog)
    window.addEventListener("scroll", this.positionDialog, { passive: true })
  }

  removePositionListeners() {
    window.removeEventListener("resize", this.positionDialog)
    window.removeEventListener("scroll", this.positionDialog)
  }

  positionDialog() {
    if (!this.dialogTarget.open) return

    const sectionRect = this.element.getBoundingClientRect()
    const left = Math.max(sectionRect.left, 0)
    const right = Math.min(sectionRect.right, window.innerWidth)
    const header = document.getElementById("gs-header")
    const top = header ? header.getBoundingClientRect().bottom : 0

    this.dialogTarget.style.position = "fixed"
    this.dialogTarget.style.left = `${left + (right - left) / 2}px`
    // The top edge sits on the header's bottom border, dropdown-panel style
    this.dialogTarget.style.top = `${top}px`
    this.dialogTarget.style.transform = "translate(-50%, 0)"
  }

  applyPreset(event) {
    if (!event.target.matches("input[name='ticket_priority_set_id']")) return
    if (this.savingPreset) {
      const selectedInput = this.presetFormTarget.querySelector("input[name='ticket_priority_set_id'][data-selected='true']")
      if (selectedInput) selectedInput.checked = true
      return
    }

    const input = event.target
    const previousInput = this.presetFormTarget.querySelector("input[name='ticket_priority_set_id'][data-selected='true']")

    this.markPresetSelected(input)
    this.persistPresetSelection(input, previousInput)
  }

  markPresetSelected(input) {
    this.presetFormTarget.querySelectorAll("input[name='ticket_priority_set_id']").forEach((radio) => {
      const selected = radio === input
      radio.dataset.selected = selected ? "true" : "false"
      const card = radio.closest("[data-team-ticket-priority-target~='presetCard']")
      this.setPresetCardSelected(card, selected)
      card?.querySelector("[data-team-ticket-priority-target~='deleteButton']")?.classList.toggle("!hidden", selected)
    })
  }

  setPresetCardSelected(card, selected) {
    if (!card) return

    card.classList.toggle("border-blue-500", selected)
    card.classList.toggle("bg-blue-50", selected)
    card.classList.toggle("border-gray-200", !selected)
    card.classList.toggle("bg-white", !selected)
    card.classList.toggle("hover:bg-gray-50", !selected)
  }

  async persistPresetSelection(input, previousInput) {
    this.savingPreset = true

    try {
      const response = await fetch(this.presetFormTarget.action, {
        method: this.presetFormTarget.method.toUpperCase(),
        body: new FormData(this.presetFormTarget),
        headers: {
          Accept: "application/json",
          "X-CSRF-Token": this.csrfToken(),
        },
        credentials: "same-origin",
      })
      const payload = await response.json().catch(() => ({}))

      if (!response.ok) throw new Error(payload.error || response.statusText)

      showFlash("notice", payload.message)
    } catch (error) {
      if (previousInput) {
        previousInput.checked = true
        this.markPresetSelected(previousInput)
      }
      showFlash("alert", error.message)
      console.error(error)
    } finally {
      this.savingPreset = false
    }
  }

  csrfToken() {
    return document.querySelector("meta[name='csrf-token']")?.content || ""
  }

  prepareForm({ action, method, presetName, rows, title, submitLabel }) {
    this.formTarget.action = action
    this.methodFieldTarget.disabled = method === "post"
    this.methodFieldTarget.value = method === "post" ? "" : method
    this.presetNameInputTarget.value = presetName
    this.modalTitleTarget.textContent = title
    this.submitLabelTarget.textContent = submitLabel
    this.replaceRows(rows)
  }

  replaceRows(rows) {
    this.rowsTarget.replaceChildren()

    rows.forEach((row) => {
      const fragment = this.templateTarget.content.cloneNode(true)
      const element = fragment.querySelector("[data-team-ticket-priority-target~='row']")
      element.querySelector("[data-field='name']").value = row.name || ""
      element.querySelector("[data-field='color']").value = row.color || "#8C92A4"
      this.rowsTarget.appendChild(fragment)
    })

    this.reindexRows()
  }

  rowsData() {
    return this.rowTargets.map((row) => ({
      name: row.querySelector("[data-field='name']")?.value || "",
      color: row.querySelector("[data-field='color']")?.value || "#8C92A4",
    }))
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
