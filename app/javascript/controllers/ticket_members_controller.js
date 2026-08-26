import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline assignee / collaborator pickers on the ticket show page. Both
// pickers live under one controller instance so picking either one can
// keep the other's option list in sync — the same person can't be both,
// so choosing someone as assignee hides them from the collaborators menu
// (and vice versa) without a page reload. Assignee is single-select (one
// PUT per pick); collaborators is multi-select (each toggle PUTs the full
// resulting id set).
export default class extends Controller {
  static targets = ["assigneeLabel", "assigneeMenu", "collaboratorLabel", "collaboratorMenu"]
  static values  = { assigneeUrl: String, collaboratorsUrl: String }

  async selectAssignee(event) {
    const item      = event.currentTarget
    const newUserId = item.dataset.userId
    const oldUserId = this._selectedAssigneeId()

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[assignee_id]", newUserId)
    body.append("_method", "put")

    const data = await this._put(this.assigneeUrlValue, body)
    if (!data) return

    this.assigneeMenuTarget.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })
    this.assigneeLabelTarget.innerHTML = item.innerHTML

    this._setCollaboratorOptionHidden(newUserId, true)
    if (oldUserId) this._setCollaboratorOptionHidden(oldUserId, false)

    showFlash("notice", data.message)
  }

  async toggleCollaborator(event) {
    const item = event.currentTarget
    item.classList.toggle("selected")

    const menu = item.closest(".dropdown-menu")
    const selected = [ ...menu.querySelectorAll(".dropdown-item.selected") ]

    const body = new FormData()
    selected.forEach((el) => body.append("ticket[collaborator_ids][]", el.dataset.userId))
    body.append("_method", "put")

    const data = await this._put(this.collaboratorsUrlValue, body)
    if (!data) {
      item.classList.toggle("selected")
      return
    }

    this._renderCollaboratorLabel(selected)
    this._setAssigneeOptionHidden(item.dataset.userId, item.classList.contains("selected"))

    showFlash("notice", data.message)
  }

  // Renders each selected collaborator as an avatar with a hover tooltip
  // (name), mirroring the server-rendered markup in team_tickets/show —
  // reuses the avatar already drawn inside the dropdown item instead of
  // re-fetching it.
  _renderCollaboratorLabel(selectedItems) {
    if (!selectedItems.length) {
      this.collaboratorLabelTarget.textContent = this.collaboratorLabelTarget.dataset.placeholder || ""
      return
    }

    this.collaboratorLabelTarget.innerHTML = selectedItems.map((el) => {
      const avatar = el.querySelector("img.rounded-full, div.rounded-full")?.outerHTML || ""
      const label  = this._esc(el.dataset.userLabel)
      return `<span class="tooltip-wrap inline-flex">${avatar}<span class="tooltip-tip tooltip-tip--below">${label}</span></span>`
    }).join("")
  }

  _esc(value) {
    const div = document.createElement("div")
    div.textContent = value == null ? "" : String(value)
    return div.innerHTML
  }

  _selectedAssigneeId() {
    return this.assigneeMenuTarget.querySelector(".dropdown-item.selected")?.dataset.userId || ""
  }

  _setCollaboratorOptionHidden(userId, hidden) {
    if (!userId) return
    this.collaboratorMenuTarget
      .querySelector(`.dropdown-item[data-user-id="${userId}"]`)
      ?.classList.toggle("hidden", hidden)
  }

  _setAssigneeOptionHidden(userId, hidden) {
    if (!userId) return
    this.assigneeMenuTarget
      .querySelector(`.dropdown-item[data-user-id="${userId}"]`)
      ?.classList.toggle("hidden", hidden)
  }

  async _put(url, body) {
    const resp = await fetch(url, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      },
      body
    })
    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || "Failed to update ticket.")
      return null
    }

    return data
  }
}
