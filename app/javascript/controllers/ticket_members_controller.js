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
  static values = { assigneeUrl: String, collaboratorsUrl: String, failedMessage: String }

  static instanceCount = 0
  static instances = new Map()

  connect() {
    // Assign unique ID to this instance. Portal mode moves the menu to
    // <body>, detaching it from `this.element`, so the ID must live on the
    // menu itself (not the wrapper) for closest() to find it after the move.
    this.instanceId = ++this.constructor.instanceCount
    this.constructor.instances.set(this.instanceId, this)
    if (this.hasAssigneeMenuTarget) {
      this.assigneeMenuTarget.setAttribute("data-ticket-members-instance-id", this.instanceId)
    }

    // Listen at document level for buttons that belong to this instance
    this._globalClickHandler = this._handleGlobalClick.bind(this)
    document.addEventListener("click", this._globalClickHandler)
  }

  disconnect() {
    document.removeEventListener("click", this._globalClickHandler)
    this.constructor.instances.delete(this.instanceId)
  }

  _handleGlobalClick(event) {
    const button = event.target.closest("[data-action*='ticket-members#selectAssignee']")
    if (!button) return

    // If the button is still inside this.element, portal mode never moved
    // it — Stimulus's own data-action dispatch already handles the click,
    // so bail out here to avoid calling selectAssignee twice.
    if (this.element.contains(button)) return

    // Find the nearest wrapper that has our instance ID
    const instanceId = button.closest("[data-ticket-members-instance-id]")?.dataset.ticketMembersInstanceId
    if (Number(instanceId) !== this.instanceId) return

    this.selectAssignee({ currentTarget: button })
  }

  async selectAssignee(event) {
    const item = event.currentTarget
    const newUserId = item.dataset.userId || item.dataset.listAssigneeUserId
    const oldUserId = this._selectedAssigneeId(item)

    // Portal mode may have moved the menu to <body>, detaching it from
    // this.element — Stimulus target lookup (assigneeMenuTarget) requires
    // staying inside the controller's DOM subtree, so use closest() instead.
    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[assignee_id]", newUserId)
    body.append("_method", "put")

    const data = await this._put(this.assigneeUrlValue, body)
    if (!data) return

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })
    this._renderAssigneeLabel(item)

    this._setCollaboratorOptionHidden(newUserId, true)
    if (oldUserId) this._setCollaboratorOptionHidden(oldUserId, false)

    showFlash("notice", data.message)
  }

  // Renders the picked assignee as just an avatar with a hover tooltip
  // (name), matching the collaborators label instead of printing the name
  // inline next to the avatar.
  _renderAssigneeLabel(item) {
    const avatar = item.querySelector("[data-avatar]")?.outerHTML || ""
    const label = this._esc(item.dataset.userLabel)

    // Picking "unassigned": a list cell shows its own short mark instead of
    // the menu item's wording.
    if (!avatar) {
      const empty = this.assigneeLabelTarget.dataset.emptyLabel
      this.assigneeLabelTarget.innerHTML = empty
        ? `<span class="text-gray-400">${this._esc(empty)}</span>`
        : item.innerHTML
      return
    }

    this.assigneeLabelTarget.innerHTML = `<span class="tooltip-wrap inline-flex">${avatar}<span class="tooltip-tip">${label}</span></span>`
  }

  async toggleCollaborator(event) {
    const item = event.currentTarget
    item.classList.toggle("selected")

    const menu = item.closest(".dropdown-menu")
    const selected = [...menu.querySelectorAll(".dropdown-item.selected")]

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
  // (name), mirroring the server-rendered markup in teams/tickets/show —
  // reuses the avatar already drawn inside the dropdown item instead of
  // re-fetching it.
  _renderCollaboratorLabel(selectedItems) {
    if (!selectedItems.length) {
      this.collaboratorLabelTarget.textContent = this.collaboratorLabelTarget.dataset.placeholder || ""
      return
    }

    this.collaboratorLabelTarget.innerHTML = selectedItems
      .map((el) => {
        const avatar = el.querySelector("[data-avatar]")?.outerHTML || ""
        const label = this._esc(el.dataset.userLabel)
        return `<span class="tooltip-wrap inline-flex">${avatar}<span class="tooltip-tip tooltip-tip--below">${label}</span></span>`
      })
      .join("")
  }

  _esc(value) {
    const div = document.createElement("div")
    div.textContent = value == null ? "" : String(value)
    return div.innerHTML
  }

  _selectedAssigneeId(item) {
    const menu = item.closest(".dropdown-menu")
    return (
      menu?.querySelector(".dropdown-item.selected")?.dataset.userId ||
      menu?.querySelector(".dropdown-item.selected")?.dataset.listAssigneeUserId ||
      ""
    )
  }

  _setCollaboratorOptionHidden(userId, hidden) {
    if (!userId || !this.hasCollaboratorMenuTarget) return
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
        Accept: "application/json",
      },
      body,
    })
    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || this.failedMessageValue)
      return null
    }

    return data
  }
}
