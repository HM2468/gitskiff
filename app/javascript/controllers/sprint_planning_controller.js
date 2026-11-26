import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"
import { showFlash } from "flash"

// Backlog planning page: moves tickets between the backlog (left pane) and
// sprint blocks (right pane) via per-row remove and sortablejs drag-and-drop.
// Both paths PATCH the same move_tickets endpoint; DOM is updated in place so
// filters/pagination state survives.
export default class extends Controller {
  static targets = ["backlog", "sprintList", "counter", "sprintGroup", "sprintSelect"]
  static values  = { moveUrl: String, canMove: Boolean }

  initialize() {
    this.sortables = new Map()
  }

  // Target lifecycle callbacks handle both the initial render and every
  // turbo-frame re-render of the backlog pane (they may fire before
  // connect(), hence the Map setup in initialize()).
  backlogTargetConnected(el) {
    this._attachSortable(el)
  }

  backlogTargetDisconnected(el) {
    this._detachSortable(el)
  }

  sprintListTargetConnected(el) {
    this._attachSortable(el)
  }

  sprintListTargetDisconnected(el) {
    this._detachSortable(el)
  }

  disconnect() {
    this.sortables.forEach((sortable) => sortable.destroy())
    this.sortables.clear()
  }

  // --- sprint selector -----------------------------------------------------
  // The shared sprints-select dropdown handles search/label; here we react to
  // its change event to show exactly one sprint block as the drop target, and
  // forward the external status filter into it.

  showSprint(event) {
    const sprintId = event.detail.id
    this.sprintGroupTargets.forEach((group) => {
      group.classList.toggle("hidden", group.dataset.sprintId !== sprintId)
    })
  }

  filterSprintStatus(event) {
    if (!this.hasSprintSelectTarget) return
    this.sprintSelectTarget.setAttribute("data-sprints-select-status-value", event.target.value)
  }

  // --- remove from sprint --------------------------------------------------

  async removeOne(event) {
    const row = event.currentTarget.closest(".planning-row")
    const id = event.currentTarget.dataset.ticketId

    const data = await this._move(id, "")
    if (!data) return

    this._adoptIntoBacklog(row)
    this._refreshCounters()
    showFlash("notice", data.message)
  }

  // --- drag & drop ---------------------------------------------------------

  _attachSortable(el) {
    if (!this.canMoveValue || this.sortables.has(el)) return

    this.sortables.set(el, Sortable.create(el, {
      group: "planning",
      sort: false,
      draggable: ".planning-row",
      ghostClass: "opacity-40",
      onEnd: (evt) => this._onDrop(evt)
    }))
  }

  _detachSortable(el) {
    this.sortables.get(el)?.destroy()
    this.sortables.delete(el)
  }

  async _onDrop(evt) {
    if (evt.to === evt.from) return

    const ticketId = evt.item.dataset.ticketId
    const targetSprintId = evt.to.dataset.sprintId || ""

    const data = await this._move(ticketId, targetSprintId)
    if (!data) {
      // Revert: put the row back where it came from.
      const siblings = evt.from.querySelectorAll(".planning-row")
      const anchor = siblings[evt.oldIndex]
      anchor ? evt.from.insertBefore(evt.item, anchor) : evt.from.appendChild(evt.item)
      return
    }

    this._normalizeRow(evt.item, targetSprintId !== "")
    evt.to.querySelector(".planning-drop-hint")?.remove()
    this._refreshCounters()
    showFlash("notice", data.message)
  }

  // --- shared helpers ------------------------------------------------------

  async _move(ticketId, sprintId) {
    const body = new FormData()
    body.append("ticket_ids[]", ticketId)
    body.append("sprint_id", sprintId)
    body.append("_method", "patch")

    const resp = await fetch(this.moveUrlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      },
      body
    })

    const data = await resp.json().catch(() => ({}))
    if (!resp.ok) {
      showFlash("alert", data.error || "Failed to move tickets.")
      return null
    }
    return data
  }

  _sprintListFor(sprintId) {
    return this.sprintListTargets.find((el) => el.dataset.sprintId === String(sprintId))
  }

  _adoptIntoBacklog(row) {
    if (!this.hasBacklogTarget) { row.remove(); return }
    this._normalizeRow(row, false)
    row.classList.add("bg-blue-50")
    setTimeout(() => row.classList.remove("bg-blue-50"), 1500)
    this.backlogTarget.prepend(row)
  }

  // The remove button is hidden while the row sits in the backlog: a row
  // that changes panes only toggles it.
  _normalizeRow(row, intoSprint) {
    row.querySelector(".planning-remove")?.classList.toggle("hidden", !intoSprint)
  }

  _refreshCounters() {
    this.counterTargets.forEach((counter) => {
      const list = this._sprintListFor(counter.dataset.sprintId)
      if (!list) return
      const size = list.querySelectorAll(".planning-row").length
      counter.textContent = counter.textContent.replace(/\d+/, size)
    })
  }
}
