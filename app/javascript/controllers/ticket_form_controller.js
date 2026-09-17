import { Controller } from "@hotwired/stimulus"

// Full-page new-ticket form driven by the backend form-meta endpoint
// (Tickets::FormMetaService): types, per-type dynamic fields and team
// members are fetched once and rendered client-side.
export default class extends Controller {
  static targets = [
    "form", "fieldSetId", "typeLabel", "typeIcon", "typeMenu",
    "fields", "assigneeLabel", "assigneeMenu",
    "priorityLabel", "priorityMenu", "sprintLabel", "sprintMenu",
    "collaboratorLabel", "collaboratorMenu", "collaboratorInputs",
    "error", "submitBtn", "datePickerTemplate", "descriptionEditor"
  ]
  static values = { url: String, metaUrl: String }

  connect() {
    this.meta = null
    this.collaboratorIds = new Set()
    this.fieldsCache = {}
    this._appliedTemplate = null
    this.loadMeta()
  }

  async loadMeta() {
    const resp = await fetch(this.metaUrlValue, { headers: { "Accept": "application/json" } })
    if (!resp.ok) return null

    this.meta = await resp.json()
    this.renderTypeMenu()
    this.renderMemberMenus()
    this.renderSprintMenu()
    // The initial payload already carries the default (issue) type's fields
    // and priorities.
    this.fieldsCache[this.meta.selected_field_set_id] = this.meta.fields
    this.prioritiesCache = { [this.meta.selected_field_set_id]: this.meta.priorities }
    this.applyType(this.meta.selected_field_set_id)
    return this.meta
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
      this.renderPriorityMenu(this.prioritiesCache[type.id] || [])
    } else {
      this.loadFieldsFor(type.id)
    }

    this.applyDescriptionTemplate(type)
  }

  // Fields and priorities change with the type: fetch meta scoped to the
  // selected type (cached per type id; stale responses are dropped on quick
  // switches).
  async loadFieldsFor(typeId) {
    const resp = await fetch(`${this.metaUrlValue}?field_set_id=${typeId}`, { headers: { "Accept": "application/json" } })
    if (!resp.ok) return

    const data = await resp.json()
    if (String(this.fieldSetIdTarget.value) !== String(typeId)) return

    this.fieldsCache[typeId] = data.fields
    this.prioritiesCache[typeId] = data.priorities
    this.renderFields(data.fields)
    this.renderPriorityMenu(data.priorities || [])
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
    grid.className = "grid grid-cols-1 gap-y-4"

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

  // -- priority / sprint ------------------------------------------------------

  // Priorities come from the selected type's priority set; switching types
  // re-renders the menu and drops a selection the new set doesn't contain.
  renderPriorityMenu(priorities) {
    this.priorityMenuTarget.replaceChildren()
    priorities.forEach((p) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "dropdown-item"
      btn.dataset.value = p.level
      btn.dataset.label = p.name
      btn.dataset.color = p.color
      btn.dataset.action = "ticket-form#pickPriority"
      btn.innerHTML = `${this.priorityDotMarkup(p.color)} ${this.esc(p.name)}`
      this.priorityMenuTarget.appendChild(btn)
    })

    const current = this.formTarget.querySelector('input[name="ticket[priority_id]"]')
    if (current && !priorities.some((p) => String(p.level) === current.value)) {
      current.remove()
      this.priorityLabelTarget.innerHTML = `<span class="text-gray-400">${this.esc(this.priorityLabelTarget.dataset.placeholder || "—")}</span>`
    }
  }

  priorityDotMarkup(color) {
    return `<span class="h-2.5 w-2.5 flex-shrink-0 rounded-full" style="background-color: ${this.esc(color || "#8C92A4")}"></span>`
  }

  pickPriority(event) {
    const item = event.currentTarget
    this._setHiddenField("ticket[priority_id]", item.dataset.value)
    this.priorityLabelTarget.innerHTML = `${this.priorityDotMarkup(item.dataset.color)}
      <span class="text-gray-800">${this.esc(item.dataset.label)}</span>`.trim()
    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  renderSprintMenu() {
    this.sprintMenuTarget.replaceChildren()
    ;(this.meta?.sprints || []).forEach((s) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "dropdown-item"
      btn.dataset.value = s.id
      btn.dataset.label = s.title
      btn.dataset.action = "ticket-form#pickSprint"
      btn.textContent = s.title
      this.sprintMenuTarget.appendChild(btn)
    })

    const clear = document.createElement("button")
    clear.type = "button"
    clear.className = "dropdown-item text-gray-500"
    clear.dataset.value = ""
    clear.dataset.label = this.sprintLabelTarget.dataset.placeholder || "—"
    clear.dataset.action = "ticket-form#pickSprint"
    clear.textContent = clear.dataset.label
    this.sprintMenuTarget.appendChild(clear)
  }

  pickSprint(event) {
    const item = event.currentTarget
    this._setHiddenField("ticket[sprint_id]", item.dataset.value)
    this.sprintLabelTarget.innerHTML = item.dataset.value
      ? `<span class="truncate text-gray-800">${this.esc(item.dataset.label)}</span>`
      : `<span class="text-gray-400">${this.esc(item.dataset.label)}</span>`
    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  _setHiddenField(name, value) {
    this.formTarget.querySelector(`input[name="${name}"]`)?.remove()
    if (value === "") return

    const hidden = document.createElement("input")
    hidden.type = "hidden"
    hidden.name = name
    hidden.value = value
    this.formTarget.appendChild(hidden)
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

      window.location.assign(data.url)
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

}
