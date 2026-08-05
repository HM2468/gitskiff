import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "row", "rows", "template"]
  static values = { urlTemplate: String }

  connect() {
    this.positionDialog = this.positionDialog.bind(this)
    this.handleDialogClose = this.handleDialogClose.bind(this)
    this.dialogTarget.addEventListener("close", this.handleDialogClose)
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
