import { Controller } from "@hotwired/stimulus"
import { renderMessageWithEmphasis } from "flash"

export default class extends Controller {
  static targets = [
    "dialog",
    "form",
    "methodField",
    "modalTitle",
    "presetNameInput",
    "rows",
    "row",
    "rowNumber",
    "submitLabel",
    "template",
    "saveError",
  ]
  static values = {
    toggleUrlTemplate: String,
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

  async toggle(event) {
    const checkbox = event.target
    const url = this.toggleUrlTemplateValue.replace(":id", checkbox.dataset.setId)

    const body = new FormData()
    body.append("enabled", checkbox.checked ? "1" : "0")
    body.append("_method", "put")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })

      this._showIndicator(checkbox, resp.ok)
      if (!resp.ok) checkbox.checked = !checkbox.checked
    } catch {
      checkbox.checked = !checkbox.checked
      this._showIndicator(checkbox, false)
    }
  }

  _showIndicator(checkbox, success) {
    const row = checkbox.closest("[data-feature-row]")
    if (!row) return
    const ind = row.querySelector("[data-indicator]")
    if (!ind) return
    ind.textContent = success ? "✓" : "✗"
    ind.className = `text-xs font-medium transition-opacity duration-300 ${success ? "text-green-600" : "text-red-500"}`
    ind.style.opacity = "1"
    clearTimeout(ind._timer)
    ind._timer = setTimeout(() => {
      ind.style.opacity = "0"
    }, 1800)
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
    this.clearSaveError()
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
      if (row.id) {
        const id = document.createElement("input")
        id.type = "hidden"
        id.dataset.field = "id"
        id.value = row.id
        element.append(id)
      }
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
      phase: row.querySelector("[data-field='phase']")?.value || "not_started",
      color: row.querySelector("[data-field='color']")?.value || "#8C92A4",
    }))
  }

  clearSaveError() {
    this.saveErrorTarget.classList.add("hidden")
    this.rowsTarget.querySelectorAll("[data-save-error]").forEach((error) => error.remove())
  }

  async save(event) {
    event.preventDefault()
    this.clearSaveError()
    const submit = event.submitter
    if (submit) submit.disabled = true
    try {
      const response = await fetch(this.formTarget.action, {
        method: "POST",
        headers: {
          Accept: "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
        },
        body: new FormData(this.formTarget),
      })
      const data = await response.json()
      if (response.ok) {
        window.location.reload()
        return
      }
      const row = data.row == null ? null : this.rowTargets[Number(data.row)]
      const title = row?.querySelector("[data-field='title']")
      if (title) {
        const error = document.createElement("p")
        error.dataset.saveError = ""
        error.className = "mt-1 text-xs text-red-600"
        error.setAttribute("role", "alert")
        renderMessageWithEmphasis(error, data.error)
        title.after(error)
        title.focus()
      } else {
        this.showSaveError(data.error)
      }
    } catch {
      this.showSaveError()
    } finally {
      if (submit) submit.disabled = false
    }
  }

  showSaveError(message) {
    renderMessageWithEmphasis(this.saveErrorTarget, message || this.formTarget.dataset.saveFailed)
    this.saveErrorTarget.classList.remove("hidden")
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
