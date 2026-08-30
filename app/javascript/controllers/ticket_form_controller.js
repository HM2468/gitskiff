import { Controller } from "@hotwired/stimulus"

// New / edit ticket dialog driven by the backend form-meta endpoint
// (Tickets::FormMetaService): types, per-type dynamic fields and team
// members are fetched once and rendered client-side.
export default class extends Controller {
  static targets = [
    "dialog", "form", "fieldSetId", "typeLabel", "typeIcon", "typeMenu",
    "fields", "assigneeLabel", "assigneeMenu",
    "collaboratorLabel", "collaboratorMenu", "collaboratorInputs",
    "error", "submitBtn", "parentId", "datePickerTemplate", "descriptionEditor",
    "namespaceAvatar", "namespaceLabel"
  ]
  static values = {
    url: String,
    metaUrl: String,
    urlTemplate: String,
    metaUrlTemplate: String,
    subTickets: { type: Boolean, default: true }
  }

  connect() {
    this._position = this._position.bind(this)
    this.meta = null
    this.collaboratorIds = new Set()
    this.fieldsCache = {}
    this._pendingParentId = null
    this._appliedTemplate = null

    // The per-row "New sub-ticket" trigger lives inside a portaled dropdown
    // menu (reparented to <body> while open by the dropdown controller), so
    // it falls outside this controller's DOM scope and a `data-action`
    // binding never fires. Delegate through a document-level listener.
    this._handleNewSubTicketClick = this._handleNewSubTicketClick.bind(this)
    if (this.subTicketsValue) document.addEventListener("click", this._handleNewSubTicketClick)

    this.metaLoaded = this.metaUrlValue ? this.loadMeta() : Promise.resolve(null)
  }

  disconnect() {
    if (this.subTicketsValue) document.removeEventListener("click", this._handleNewSubTicketClick)
  }

  async loadMeta() {
    const resp = await fetch(this.metaUrlValue, { headers: { "Accept": "application/json" } })
    if (!resp.ok) return null

    this.meta = await resp.json()
    this.renderTypeMenu()
    this.renderMemberMenus()
    // The initial payload already carries the default (issue) type's fields.
    this.fieldsCache[this.meta.selected_field_set_id] = this.meta.fields
    this.applyType(this.meta.selected_field_set_id)
    return this.meta
  }

  open(event) {
    event?.currentTarget.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
    this.reset()
    this.metaLoaded.then(() => this.reset())

    this.dialogTarget.showModal()
    this._position()
    window.addEventListener("resize", this._position)
    window.addEventListener("scroll", this._position, { passive: true })
  }

  async selectNamespace(event) {
    const item = event.currentTarget
    const path = item.dataset.namespacePath
    if (!path || !this.hasMetaUrlTemplateValue || !this.hasUrlTemplateValue) return

    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
    item.parentElement?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })

    if (this.hasNamespaceLabelTarget) this.namespaceLabelTarget.textContent = item.dataset.namespaceName
    if (this.hasNamespaceAvatarTarget) {
      this.namespaceAvatarTarget.innerHTML = item.querySelector("[data-namespace-avatar]")?.innerHTML || ""
    }

    const encodedPath = path.split("/").map(encodeURIComponent).join("/")
    this.metaUrlValue = this.metaUrlTemplateValue.replace("__namespace__", encodedPath)
    this.urlValue = this.urlTemplateValue.replace("__namespace__", encodedPath)
    this.meta = null
    this.fieldsCache = {}
    this.typeLabelTarget.textContent = "…"
    this.typeIconTarget.replaceChildren()
    this.typeMenuTarget.replaceChildren()
    this.fieldsTarget.replaceChildren()
    this.assigneeMenuTarget.replaceChildren()
    this.collaboratorMenuTarget.replaceChildren()
    this.submitBtnTarget.disabled = true

    this.metaLoaded = this.loadMeta()
    await this.metaLoaded
    this.reset()
    this.submitBtnTarget.disabled = !this.meta
  }

  _handleNewSubTicketClick(event) {
    const trigger = event.target.closest("[data-new-sub-ticket-parent-id]")
    if (!trigger) return

    this._pendingParentId = trigger.dataset.newSubTicketParentId
    trigger.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
    this.open()
  }

  close() {
    this.dialogTarget.close()
    this._pendingParentId = null
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  reset() {
    this.formTarget.reset()
    this.hideError()
    this.collaboratorIds.clear()
    this.renderCollaborators()

    if (this.hasParentIdTarget) {
      this.parentIdTarget.value = this._pendingParentId || ""
    }

    if (this.meta) this.applyType(this.meta.selected_field_set_id)
  }

  // Prefills the description editor with the per-type template
  // (Tickets::FormMetaService#description_templates, keyed by type_name with
  // a `general` fallback for custom types). Only applies when the field is
  // empty or still holds the previously applied template, so switching types
  // swaps the template but a draft the user is editing is never clobbered.
  applyDescriptionTemplate(type) {
    if (!this.hasDescriptionEditorTarget) return

    const textarea = this.descriptionEditorTarget.querySelector("[data-markdown-editor-target='input']")
    if (!textarea) return

    const templates = this.meta?.description_templates || {}
    const template = templates[type?.type_name] ?? templates.general ?? ""
    if (textarea.value.trim() !== "" && textarea.value !== this._appliedTemplate) return

    const editorEl = this.descriptionEditorTarget.querySelector("[data-controller~='markdown-editor']")
    const editor = editorEl && this.application.getControllerForElementAndIdentifier(editorEl, "markdown-editor")
    editor?.setContent(template)
    this._appliedTemplate = template
  }

  // -- type selection -------------------------------------------------------

  selectType(event) {
    this.applyType(event.currentTarget.dataset.value)
    event.currentTarget.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  applyType(typeId) {
    const type = this.meta?.types?.find((t) => String(t.id) === String(typeId)) || this.meta?.types?.[0]
    if (!type) return

    this.typeLabelTarget.textContent = type.name
    this.typeIconTarget.innerHTML = this.typeBadgeMarkup(type)
    this.fieldSetIdTarget.value = type.id

    if (this.fieldsCache[type.id]) {
      this.renderFields(this.fieldsCache[type.id])
    } else {
      this.loadFieldsFor(type.id)
    }

    this.applyDescriptionTemplate(type)
  }

  // Fields change with the type: fetch meta scoped to the selected type
  // (cached per type id; stale responses are dropped on quick switches).
  async loadFieldsFor(typeId) {
    const resp = await fetch(`${this.metaUrlValue}?field_set_id=${typeId}`, { headers: { "Accept": "application/json" } })
    if (!resp.ok) return

    const data = await resp.json()
    if (String(this.fieldSetIdTarget.value) !== String(typeId)) return

    this.fieldsCache[typeId] = data.fields
    this.renderFields(data.fields)
  }

  renderTypeMenu() {
    this.typeMenuTarget.replaceChildren()
    ;(this.meta?.types || []).forEach((type) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "dropdown-item"
      btn.dataset.value = type.id
      btn.dataset.action = "ticket-form#selectType"
      btn.innerHTML = `${this.typeBadgeMarkup(type)} ${this.esc(type.name)}`
      this.typeMenuTarget.appendChild(btn)
    })
  }

  // System types carry a remix icon; custom types fall back to a color dot.
  typeBadgeMarkup(type) {
    if (type.icon) {
      return `<span class="text-base leading-none" style="color: ${this.esc(type.color || '#8C92A4')}"><i class="${this.esc(type.icon)}"></i></span>`
    }
    return `<span class="h-2.5 w-2.5 rounded-full" style="background-color: ${this.esc(type.color || '#8C92A4')}"></span>`
  }

  // -- dynamic fields -------------------------------------------------------

  renderFields(fields) {
    this.fieldsTarget.replaceChildren()
    if (!fields?.length) return

    const grid = document.createElement("div")
    grid.className = "grid grid-cols-1 gap-x-4 gap-y-4 sm:grid-cols-2"

    fields.forEach((field) => {
      grid.insertAdjacentHTML("beforeend", this.fieldMarkup(field))
    })
    this.fieldsTarget.appendChild(grid)
  }

  fieldMarkup(field) {
    const name = `ticket_field_values[${field.id}]`
    const label = `<label class="form-label">${this.esc(field.name)}${field.required ? ' <span class="text-red-500">*</span>' : ""}</label>`
    const wide = field.value_type === "textarea" ? " sm:col-span-2" : ""

    switch (field.value_type) {
      case "textarea":
        return `<div class="${wide.trim()}">${label}
          <textarea name="${name}" rows="3" class="form-input" placeholder="${this.esc(field.placeholder || "")}"></textarea></div>`
      case "number":
        return `<div>${label}
          <input type="number" step="0.1" min="0" name="${name}" class="form-input" placeholder="${this.esc(field.placeholder || "")}"></div>`
      case "date":
      case "datetime":
        return `<div>${label}${this.datePickerMarkup(name)}</div>`
      case "boolean":
        return `<div>${label}
          <label class="flex h-10 items-center gap-2 text-sm text-gray-700">
            <input type="checkbox" name="${name}" value="true" class="h-4 w-4 rounded border-gray-300 text-sky-600 focus:ring-sky-500">
            <span class="text-gray-500">${this.esc(field.placeholder || "")}</span>
          </label></div>`
      case "enum":
        return `<div>${label}${this.dropdownMarkup(name, field.options, false, field.id)}</div>`
      case "multi_enum":
        return `<div>${label}${this.dropdownMarkup(name, field.options, true, field.id)}</div>`
      case "user":
        return `<div>${label}${this.dropdownMarkup(name, this.userOptions(), false, field.id)}</div>`
      default:
        return `<div>${label}
          <input type="text" name="${name}" class="form-input" placeholder="${this.esc(field.placeholder || "")}"></div>`
    }
  }

  // Clones the shared date picker partial (rendered once into a <template>
  // by the server) so dynamic date/datetime fields use the exact same markup
  // as every other date picker in the app.
  datePickerMarkup(name) {
    return this.datePickerTemplateTarget.innerHTML.replaceAll("__FIELD_NAME__", this.esc(name))
  }

  userOptions() {
    return (this.meta?.members || []).map((m) => ({ id: m.id, value: m.name, avatar_url: m.avatar_url }))
  }

  dropdownMarkup(name, options, multi, fieldId) {
    const items = (options || []).map((opt) => `
      <button type="button" class="dropdown-item" data-value="${this.esc(opt.id)}"
              data-label="${this.esc(opt.value)}"
              data-action="${multi ? "ticket-form#toggleMultiOption" : "ticket-form#pickFieldValue"}"
              ${multi ? "" : `data-field-input="${name}"`}>
        ${opt.avatar_url
          ? `<img src="${this.esc(opt.avatar_url)}" class="w-4 h-4 rounded-full object-cover" alt="">`
          : ""}
        ${this.esc(opt.value)}
      </button>`).join("")

    return `
      <div class="relative" data-controller="dropdown">
        <button type="button"
                class="flex h-10 w-full items-center justify-between gap-2 rounded-md border border-gray-300 bg-white px-3 text-sm text-gray-800 hover:bg-gray-50"
                data-action="dropdown#toggle">
          <span data-field-label="${fieldId}">${multi ? "" : this.t("unselected")}</span>
          <i class="ri-arrow-down-s-line text-gray-400 text-xs"></i>
        </button>
        <div data-dropdown-target="menu" class="dropdown-menu bottom-full mb-1 left-0 hidden w-44 max-h-60 overflow-y-auto">${items}</div>
        <input type="hidden" name="${name}">
      </div>`
  }

  pickFieldValue(event) {
    const item = event.currentTarget
    const dropdown = item.closest("[data-controller='dropdown']")

    const hidden = dropdown?.querySelector("input[type='hidden']")
    if (hidden) hidden.value = item.dataset.value

    const fieldLabel = dropdown?.querySelector("[data-field-label]")
    if (fieldLabel) fieldLabel.textContent = item.dataset.label

    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  toggleMultiOption(event) {
    const item = event.currentTarget
    item.classList.toggle("selected")

    const wrapper = item.closest("[data-controller='dropdown']")
    const menu = item.closest("[data-dropdown-target='menu']")
    const selected = [...menu.querySelectorAll(".dropdown-item.selected")]

    const hidden = wrapper.querySelector("input[type='hidden']")
    if (hidden) hidden.value = selected.map((el) => el.dataset.value).join(",")

    const label = wrapper.querySelector("[data-field-label]")
    if (label) label.textContent = selected.map((el) => el.dataset.label).join(", ")
  }

  // -- assignee / collaborators ---------------------------------------------

  renderMemberMenus() {
    this.renderAssigneeMenu()
    this.renderCollaboratorMenu()
  }

  renderAssigneeMenu() {
    this.assigneeMenuTarget.replaceChildren()
    ;(this.meta?.members || []).forEach((m) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "dropdown-item"
      btn.dataset.value = m.id
      btn.dataset.label = m.name
      btn.dataset.action = "ticket-form#pickAssignee"
      btn.innerHTML = `${this.avatarMarkup(m)} ${this.esc(m.name)}`
      this.assigneeMenuTarget.appendChild(btn)
    })
  }

  renderCollaboratorMenu() {
    this.collaboratorMenuTarget.replaceChildren()
    ;(this.meta?.members || []).forEach((m) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "dropdown-item"
      btn.dataset.value = m.id
      btn.dataset.label = m.name
      btn.dataset.action = "ticket-form#toggleCollaborator"
      btn.innerHTML = `${this.avatarMarkup(m)} ${this.esc(m.name)}`
      this.collaboratorMenuTarget.appendChild(btn)
    })
  }

  avatarMarkup(member) {
    return member.avatar_url
      ? `<img src="${this.esc(member.avatar_url)}" class="h-5 w-5 flex-shrink-0 rounded-full object-cover" alt="">`
      : `<span class="h-5 w-5 flex-shrink-0 rounded-full text-xs text-white font-bold select-none inline-flex items-center justify-center" style="background-color:${this.esc(member.avatar_color || "#6B7280")}">${this.esc((member.name || "?")[0].toUpperCase())}</span>`
  }

  pickAssignee(event) {
    const item = event.currentTarget
    const existing = this.formTarget.querySelector('input[name="ticket[assignee_id]"]')
    if (existing) existing.remove()

    const hidden = document.createElement("input")
    hidden.type = "hidden"
    hidden.name = "ticket[assignee_id]"
    hidden.value = item.dataset.value
    this.formTarget.appendChild(hidden)

    this.assigneeLabelTarget.innerHTML = `${item.querySelector("img, span.rounded-full")?.outerHTML || ""}
      <span class="text-gray-800">${this.esc(item.dataset.label)}</span>`.trim()
    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  toggleCollaborator(event) {
    const item = event.currentTarget
    const id = item.dataset.value
    if (this.collaboratorIds.has(id)) {
      this.collaboratorIds.delete(id)
    } else {
      this.collaboratorIds.add(id)
    }
    item.classList.toggle("selected", this.collaboratorIds.has(id))
    this.renderCollaborators()
  }

  renderCollaborators() {
    this.collaboratorInputsTarget.replaceChildren()

    const selectedItems = []
    this.collaboratorIds.forEach((id) => {
      const hidden = document.createElement("input")
      hidden.type = "hidden"
      hidden.name = "ticket[collaborator_ids][]"
      hidden.value = id
      this.collaboratorInputsTarget.appendChild(hidden)

      const item = this.collaboratorMenuTarget.querySelector(`[data-value="${id}"]`)
      if (item) selectedItems.push(item)
    })

    const placeholder = this.collaboratorLabelTarget.dataset.placeholder || ""
    this.collaboratorLabelTarget.innerHTML = selectedItems.length
      ? selectedItems.map((item) => {
          const avatar = item.querySelector("img.rounded-full, span.rounded-full")?.outerHTML || ""
          const label = this.esc(item.dataset.label)
          return `<span class="tooltip-wrap inline-flex">${avatar}<span class="tooltip-tip tooltip-tip--below">${label}</span></span>`
        }).join("")
      : `<span class="text-gray-400">${this.esc(placeholder)}</span>`
  }

  // -- submit ----------------------------------------------------------------

  async submit(event) {
    event.preventDefault()
    this.hideError()
    this.submitBtnTarget.disabled = true

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body: new FormData(this.formTarget)
      })

      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) {
        this.showError(data.error || "Create failed")
        return
      }

      this.close()
      window.location.reload()
    } catch {
      this.showError("Create failed")
    } finally {
      this.submitBtnTarget.disabled = false
    }
  }

  showError(message) {
    this.errorTarget.textContent = message
    this.errorTarget.classList.remove("hidden")
  }

  hideError() {
    this.errorTarget.classList.add("hidden")
    this.errorTarget.textContent = ""
  }

  t(key) {
    const texts = { unselected: "—" }
    return texts[key] || ""
  }

  esc(value) {
    const div = document.createElement("div")
    div.textContent = value == null ? "" : String(value)
    return div.innerHTML
  }

  _position() {
    if (!this.dialogTarget.open) return
    const rect = this.element.getBoundingClientRect()
    this.dialogTarget.style.position = "fixed"
    this.dialogTarget.style.left = `${Math.max(rect.left, 0) + rect.width / 2}px`
    this.dialogTarget.style.top = "50vh"
    this.dialogTarget.style.transform = "translate(-50%, -50%)"
  }
}
