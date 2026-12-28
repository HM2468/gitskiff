import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

export default class extends Controller {
  static targets = [
    "dialog",
    "form",
    "row",
    "rows",
    "template",
    "fieldsDialog",
    "fieldsTitle",
    "fieldsBody",
    "typeDialogTitle",
    "typeDialogHint",
    "typeDialogSubmit",
    "identKeyInput",
    "identKeyCount",
  ]
  static values = { urlTemplate: String, saveFailedMessage: String }

  connect() {
    this.positionDialog = this.positionDialog.bind(this)
    this.handleDialogClose = this.handleDialogClose.bind(this)
    this.dialogTarget.addEventListener("close", this.handleDialogClose)
    this.positionFieldsDialog = this.positionFieldsDialog.bind(this)
    this.handleFieldsDialogClose = this.handleFieldsDialogClose.bind(this)
    this.fieldsDialogTarget.addEventListener("close", this.handleFieldsDialogClose)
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

  async updateStateSet(event) {
    const item = event.currentTarget
    const wrapper = item.closest("[data-state-set-select]")
    if (!wrapper) return

    const url = this.urlTemplateValue.replace(":id", wrapper.dataset.typeId)
    const previousValue = wrapper.dataset.previousValue

    const body = new FormData()
    body.append("ticket_state_set_id", item.dataset.value)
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

      this._showIndicator(item, resp.ok)
      if (resp.ok) {
        wrapper.dataset.previousValue = item.dataset.value
      } else {
        this._revertStateSetSelection(wrapper, previousValue)
      }
    } catch {
      this._revertStateSetSelection(wrapper, previousValue)
      this._showIndicator(item, false)
    }
  }

  _revertStateSetSelection(wrapper, previousValue) {
    const label = wrapper.querySelector("[data-select-option-label]")
    const menu = wrapper.querySelector("[data-dropdown-target='menu']")
    const previous = menu?.querySelector(`.dropdown-item[data-value='${previousValue}']`)
    if (label && previous) label.textContent = previous.textContent.trim()
    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el.dataset.value === previousValue?.toString())
    })
  }

  // The new/edit custom-type dialog is one and the same; edit mode just
  // prefills it and submits to the update endpoint instead.
  openNewModal() {
    this.editingTypeId = null
    this.setDialogMode(false)
    this.rowsTarget.replaceChildren()
    for (let i = 0; i < 3; i += 1) this.addField()
    this.formTarget.reset()
    this.formTarget.elements["type_name"].disabled = false
    // The key suggestion follows the type name until the user types a key
    this.identKeyEdited = false
    this.updateIdentKeyCount()
    this.dialogTarget.showModal()
    this.positionDialog()
    this.addPositionListeners()
  }

  openCustomEdit(event) {
    const btn = event.currentTarget
    this.editingTypeId = btn.dataset.typeId
    this.setDialogMode(true)

    this.formTarget.reset()
    this.rowsTarget.replaceChildren()

    // System type names are i18n-backed — shown but not editable
    this.formTarget.elements["type_name"].disabled = Boolean(btn.dataset.systemType)
    this.formTarget.elements["type_name"].value = btn.dataset.typeName || ""
    this.formTarget.elements["color"].value = btn.dataset.color || "#8C92A4"
    this.identKeyEdited = true
    this.identKeyInputTarget.value = btn.dataset.identKey || ""
    this.updateIdentKeyCount()

    const stateHidden = this.formTarget.elements["ticket_state_set_id"]
    const stateWrapper = stateHidden?.closest("[data-controller='select-option']")
    stateHidden.value = btn.dataset.stateSetId || ""
    const stateItem = stateWrapper?.querySelector(`.dropdown-item[data-value="${btn.dataset.stateSetId}"]`)
    if (stateItem) {
      const label = stateWrapper.querySelector("[data-select-option-label]")
      label.textContent = label.title = stateItem.textContent.trim()
    }

    let fields = []
    try {
      fields = JSON.parse(btn.dataset.fields || "[]")
    } catch {}
    fields.forEach((f) => this.addField(f.name, f.value_type, f.id))

    this.dialogTarget.showModal()
    this.positionDialog()
    this.addPositionListeners()
  }

  setDialogMode(editing) {
    const d = this.dialogTarget.dataset
    this.typeDialogTitleTarget.textContent = editing ? d.editTitle : d.newTitle
    this.typeDialogHintTarget.textContent = editing ? d.editHint : d.newHint
    this.typeDialogSubmitTarget.textContent = editing ? d.editSubmit : d.newSubmit
  }

  // While a new type is being named, the key is suggested from the name
  // (same rule as the server default: its letters only — a number in the
  // name never lands in the key — and nothing when fewer than the field's
  // minimum are left); once the user typed a key it is theirs
  suggestIdentKey() {
    if (this.identKeyEdited) return
    const input = this.identKeyInputTarget
    const letters = this.formTarget.elements["type_name"].value.toUpperCase().replace(/[^A-Z]/g, "")
    input.value = letters.length < input.minLength ? "" : letters.slice(0, input.maxLength)
    this.updateIdentKeyCount()
  }

  // Uppercase letters / digits only, a letter first, capped at the field's
  // maxlength so the stored key never has to be truncated
  formatIdentKey() {
    const input = this.identKeyInputTarget
    this.identKeyEdited = true
    const formatted = this._identKeyFrom(input.value)
    if (input.value !== formatted) input.value = formatted
    this.updateIdentKeyCount()
  }

  _identKeyFrom(value) {
    return value
      .toUpperCase()
      .replace(/[^A-Z0-9]/g, "")
      .replace(/^[0-9]+/, "")
      .slice(0, this.identKeyInputTarget.maxLength)
  }

  updateIdentKeyCount() {
    const len = this.identKeyInputTarget.value.length
    this.identKeyCountTarget.textContent = this.identKeyCountTarget.textContent.replace(/^\d+/, len)
  }

  // Unified fetch submit for create AND edit: instant button feedback, the
  // dialog stays open until the server answers, errors are shown inline
  // without losing the form contents.
  async handleSubmit(event) {
    event.preventDefault()

    const editing = Boolean(this.editingTypeId)
    const url = editing ? this.urlTemplateValue.replace(":id", this.editingTypeId) : this.formTarget.action
    const body = new FormData(this.formTarget)
    if (editing) body.append("_method", "put")

    const submitBtn = this.formTarget.querySelector('[type="submit"]')
    const original = submitBtn.innerHTML
    submitBtn.disabled = true
    submitBtn.innerHTML = '<i class="ri-loader-4-line animate-spin"></i>'

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok || data.error) {
        submitBtn.disabled = false
        submitBtn.innerHTML = original
        showFlash("alert", data.error || this.saveFailedMessageValue)
        return
      }

      this.closeModal()
      window.location.reload()
    } catch {
      submitBtn.disabled = false
      submitBtn.innerHTML = original
      showFlash("alert", this.saveFailedMessageValue)
    }
  }

  _showIndicator(control, success) {
    const row = control.closest("[data-feature-row]")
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
    const header = document.getElementById("gs-header")
    const top = header ? header.getBoundingClientRect().bottom : 0

    dialog.style.position = "fixed"
    dialog.style.left = `${left + (right - left) / 2}px`
    // The top edge sits on the header's bottom border, dropdown-panel style
    dialog.style.top = `${top}px`
    dialog.style.transform = "translate(-50%, 0)"
  }

  addField(name = "", valueType = "", id = "") {
    const fragment = this.templateTarget.content.cloneNode(true)
    const row = fragment.querySelector("[data-team-ticket-type-target~='row']")
    row.querySelector('[data-field="name"]').value = name
    row.querySelector('[data-field="id"]').value = id

    const hidden = row.querySelector('input[data-field="value_type"]')
    if (hidden && valueType) {
      hidden.value = valueType
      const item = row.querySelector(`.dropdown-item[data-value="${valueType}"]`)
      if (item) {
        const label = row.querySelector("[data-select-option-label]")
        label.textContent = label.title = item.textContent.trim()
      }
    }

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
