import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "row", "rows", "template", "editDialog", "editStateSetSelect", "fieldsDialog", "fieldsTitle", "fieldsBody"]
  static values = { urlTemplate: String }

  connect() {
    this.positionDialog = this.positionDialog.bind(this)
    this.handleDialogClose = this.handleDialogClose.bind(this)
    this.dialogTarget.addEventListener("close", this.handleDialogClose)
    this.positionEditDialog = this.positionEditDialog.bind(this)
    this.handleEditDialogClose = this.handleEditDialogClose.bind(this)
    this.editDialogTarget.addEventListener("close", this.handleEditDialogClose)
    this.positionFieldsDialog = this.positionFieldsDialog.bind(this)
    this.handleFieldsDialogClose = this.handleFieldsDialogClose.bind(this)
    this.fieldsDialogTarget.addEventListener("close", this.handleFieldsDialogClose)
    this.editTypeId = null
  }

  disconnect() {
    this.dialogTarget.removeEventListener("close", this.handleDialogClose)
    this.removePositionListeners()
  }

  async toggle(event) {
    const checkbox = event.target
    const url = this.urlTemplateValue.replace(":id", checkbox.dataset.typeId)

    const body = new FormData()
    body.append("visible", checkbox.checked ? "1" : "0")
    body.append("_method", "put")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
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
    ind._timer = setTimeout(() => { ind.style.opacity = "0" }, 1800)
  }

  openNewModal() {
    this.rowsTarget.replaceChildren()
    for (let i = 0; i < 3; i += 1) this.addField()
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
    this._centerDialog(this.dialogTarget)
  }

  openEdit(event) {
    const btn = event.currentTarget
    this.editTypeId = btn.dataset.typeId
    this.editStateSetSelectTarget.value = btn.dataset.stateSetId
    this.editDialogTarget.showModal()
    this.positionEditDialog()
    window.addEventListener("resize", this.positionEditDialog)
    window.addEventListener("scroll", this.positionEditDialog, { passive: true })
  }

  closeEditModal() {
    this.editDialogTarget.close()
  }

  backdropCloseEdit(event) {
    if (event.target === this.editDialogTarget) this.closeEditModal()
  }

  handleEditDialogClose() {
    window.removeEventListener("resize", this.positionEditDialog)
    window.removeEventListener("scroll", this.positionEditDialog)
  }

  positionEditDialog() {
    if (!this.editDialogTarget.open) return
    this._centerDialog(this.editDialogTarget)
  }

  async submitEdit() {
    if (!this.editTypeId) return

    const url = this.urlTemplateValue.replace(":id", this.editTypeId)
    const body = new FormData()
    body.append("ticket_state_set_id", this.editStateSetSelectTarget.value)
    body.append("_method", "put")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })

      if (!resp.ok) {
        const data = await resp.json().catch(() => ({}))
        alert(data.error || "Update failed")
        return
      }

      const select = this.editStateSetSelectTarget
      const badge = document.querySelector(`[data-state-set-name="${this.editTypeId}"]`)
      if (badge) {
        const label = select.options[select.selectedIndex]?.text
        badge.textContent = select.dataset.labelTemplate.replace(":name", label)
      }
      this.closeEditModal()
    } catch {
      alert("Update failed")
    }
  }

  openFields(event) {
    const btn = event.currentTarget
    const template = document.querySelector(`template[data-fields-template="${btn.dataset.typeId}"]`)

    this.fieldsTitleTarget.textContent = btn.dataset.typeName
    this.fieldsBodyTarget.replaceChildren()
    if (template) this.fieldsBodyTarget.appendChild(template.content.cloneNode(true))

    this.fieldsDialogTarget.showModal()
    this.positionFieldsDialog()
    window.addEventListener("resize", this.positionFieldsDialog)
    window.addEventListener("scroll", this.positionFieldsDialog, { passive: true })
  }

  closeFieldsModal() {
    this.fieldsDialogTarget.close()
  }

  backdropCloseFields(event) {
    if (event.target === this.fieldsDialogTarget) this.closeFieldsModal()
  }

  handleFieldsDialogClose() {
    window.removeEventListener("resize", this.positionFieldsDialog)
    window.removeEventListener("scroll", this.positionFieldsDialog)
  }

  positionFieldsDialog() {
    if (!this.fieldsDialogTarget.open) return
    this._centerDialog(this.fieldsDialogTarget)
  }

  _centerDialog(dialog) {
    const sectionRect = this.element.getBoundingClientRect()
    const left = Math.max(sectionRect.left, 0)
    const right = Math.min(sectionRect.right, window.innerWidth)
    const top = Math.max(sectionRect.top, 0)
    const bottom = Math.min(sectionRect.bottom, window.innerHeight)

    dialog.style.position = "fixed"
    dialog.style.left = `${left + (right - left) / 2}px`
    dialog.style.top = `${top + (bottom - top) / 2}px`
    dialog.style.transform = "translate(-50%, -50%)"
  }

  addField() {
    const fragment = this.templateTarget.content.cloneNode(true)
    this.rowsTarget.appendChild(fragment)
    this.reindexRows()
  }

  removeField(event) {
    event.currentTarget.closest("[data-team-ticket-type-target~='row']")?.remove()
    this.reindexRows()
  }

  reindexRows() {
    this.rowTargets.forEach((row, index) => {
      row.querySelectorAll("[data-field]").forEach((input) => {
        input.name = `fields[${index}][${input.dataset.field}]`
      })
    })
  }
}
