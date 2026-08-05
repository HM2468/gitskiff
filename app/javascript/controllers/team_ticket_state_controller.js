import { Controller } from "@hotwired/stimulus"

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
    const encodedStates = event.currentTarget.dataset.encodedStates || "%5B%5D"

    this.prepareForm({
      action: event.currentTarget.dataset.updateUrl,
      method: "put",
      presetName: event.currentTarget.dataset.presetName || this.defaultPresetNameValue,
      rows: JSON.parse(decodeURIComponent(encodedStates)),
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
    const top = Math.max(sectionRect.top, 0)
    const bottom = Math.min(sectionRect.bottom, window.innerHeight)

    this.dialogTarget.style.position = "fixed"
    this.dialogTarget.style.left = `${left + (right - left) / 2}px`
    this.dialogTarget.style.top = `${top + (bottom - top) / 2}px`
    this.dialogTarget.style.transform = "translate(-50%, -50%)"
  }

  applyPreset(event) {
    if (!event.target.matches("input[name='ticket_state_set_id']")) return
    if (this.savingPreset) {
      const selectedInput = this.presetFormTarget.querySelector("input[name='ticket_state_set_id'][data-selected='true']")
      if (selectedInput) selectedInput.checked = true
      return
    }

    const input = event.target
    const previousInput = this.presetFormTarget.querySelector("input[name='ticket_state_set_id'][data-selected='true']")

    this.markPresetSelected(input)
    this.persistPresetSelection(input, previousInput)
  }

  markPresetSelected(input) {
    this.presetFormTarget.querySelectorAll("input[name='ticket_state_set_id']").forEach((radio) => {
      const selected = radio === input
      radio.dataset.selected = selected ? "true" : "false"
      const card = radio.closest("[data-team-ticket-state-target~='presetCard']")
      this.setPresetCardSelected(card, selected)
      card?.querySelector("[data-team-ticket-state-target~='deleteButton']")?.classList.toggle("!hidden", selected)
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

      this.showFlash("notice", payload.message)
    } catch (error) {
      if (previousInput) {
        previousInput.checked = true
        this.markPresetSelected(previousInput)
      }
      this.showFlash("alert", error.message)
      console.error(error)
    } finally {
      this.savingPreset = false
    }
  }

  csrfToken() {
    return document.querySelector("meta[name='csrf-token']")?.content || ""
  }

  showFlash(type, message) {
    if (!message) return

    const container = this.flashContainer()
    const flash = document.createElement("div")
    flash.id = `flash-${type}-${this.rowTargets.length}-${container.childElementCount}`
    flash.className = this.flashClass(type)
    flash.dataset.controller = "flash"
    flash.dataset.flashDurationValue = "3000"

    const text = document.createElement("span")
    text.className = "flex-1"
    text.textContent = message

    const button = document.createElement("button")
    button.type = "button"
    button.className = "ml-3 text-current opacity-50 hover:opacity-100 leading-none"
    button.dataset.action = "flash#dismiss"
    button.textContent = "×"

    flash.append(text, button)
    container.appendChild(flash)
  }

  flashContainer() {
    let container = document.querySelector("[data-flash-container]")

    if (!container) {
      container = document.createElement("div")
      container.dataset.flashContainer = ""
      container.className = "fixed top-4 left-1/2 -translate-x-1/2 z-50 flex flex-col gap-2 w-full max-w-3xl px-4 pointer-events-none"
      document.body.appendChild(container)
    }

    return container
  }

  flashClass(type) {
    const base = "pointer-events-auto flex items-center w-full px-4 py-3 rounded-xl shadow-lg text-sm"
    const variants = {
      notice: "bg-green-50 text-green-800 border border-green-200",
      alert: "bg-red-50 text-red-800 border border-red-200",
      info: "bg-blue-50 text-blue-800 border border-blue-200",
    }

    return `${base} ${variants[type] || variants.info}`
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
      const element = fragment.querySelector("[data-team-ticket-state-target~='row']")
      element.querySelector("[data-field='title']").value = row.title || ""
      element.querySelector("[data-field='color']").value = row.color || "#8C92A4"

      const phase = element.querySelector("[data-field='phase']")
      if (phase && row.phase) phase.value = row.phase

      this.rowsTarget.appendChild(fragment)
    })

    this.reindexRows()
  }

  rowsData() {
    return this.rowTargets.map((row) => ({
      title: row.querySelector("[data-field='title']")?.value || "",
      phase: row.querySelector("[data-field='phase']")?.value || "open",
      color: row.querySelector("[data-field='color']")?.value || "#8C92A4",
    }))
  }

  addRow() {
    const fragment = this.templateTarget.content.cloneNode(true)
    this.rowsTarget.appendChild(fragment)
    this.reindexRows()
  }

  removeRow(event) {
    event.currentTarget.closest("[data-team-ticket-state-target~='row']")?.remove()
    this.reindexRows()
  }

  reindexRows() {
    this.rowTargets.forEach((row, index) => {
      const number = row.querySelector("[data-team-ticket-state-target~='rowNumber']")
      if (number) number.textContent = index + 1

      row.querySelectorAll("[data-field]").forEach((input) => {
        input.name = `states[${index}][${input.dataset.field}]`
      })
    })
  }
}
