import { Controller } from "@hotwired/stimulus"
import Sortable from "sortablejs"
import { showFlash } from "flash"

// Backlog planning page: moves tickets between the backlog (left pane) and
// sprint blocks (right pane) via checkbox bulk-move, per-row remove, and
// sortablejs drag-and-drop. All three paths PATCH the same move_tickets
// endpoint; DOM is updated in place so filters/pagination state survives.
export default class extends Controller {
  static targets = ["backlog", "sprintList", "checkbox", "selectAll", "bulkBar", "count", "counter",
                    "sprintGroup", "sprintSearch", "sprintStatusFilter",
                    "sprintOption", "sprintOptionEmpty", "sprintSelectorLabel"]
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
  // Search + status filter narrow the SELECTOR's option list (client-side);
  // picking an option shows exactly one sprint block as the drop target.

  filterSprints() {
    const query = this.hasSprintSearchTarget ? this.sprintSearchTarget.value.trim().toLowerCase() : ""
    const status = this.hasSprintStatusFilterTarget ? this.sprintStatusFilterTarget.value : ""
    let visible = 0
    this.sprintOptionTargets.forEach((option) => {
      const miss = (query !== "" && !option.dataset.sprintTitle.includes(query)) ||
                   (status !== "" && option.dataset.sprintStatus !== status)
      option.classList.toggle("hidden", miss)
      if (!miss) visible++
    })
    if (this.hasSprintOptionEmptyTarget) this.sprintOptionEmptyTarget.classList.toggle("hidden", visible > 0)
  }

  selectSprint(event) {
    const option = event.currentTarget
    const sprintId = option.dataset.sprintId

    this.sprintOptionTargets.forEach((el) => el.classList.toggle("selected", el === option))
    if (this.hasSprintSelectorLabelTarget) {
      this.sprintSelectorLabelTarget.textContent = option.querySelector("span")?.textContent.trim() || ""
    }
    this.sprintGroupTargets.forEach((group) => {
      group.classList.toggle("hidden", group.dataset.sprintId !== sprintId)
    })
    option.closest(".dropdown-menu")?.classList.add("hidden")
  }

  // --- selection / bulk move ---------------------------------------------

  toggleSelection() {
    this._syncBulkBar()
  }

  toggleAll(event) {
    this.checkboxTargets.forEach((box) => { box.checked = event.target.checked })
    this._syncBulkBar()
  }

  async bulkMove(event) {
    const sprintId = event.currentTarget.dataset.sprintId
    const ids = this._selectedIds()
    if (ids.length === 0) return

    event.currentTarget.closest(".dropdown-menu")?.classList.add("hidden")

    const data = await this._move(ids, sprintId)
    if (!data) return

    const list = this._sprintListFor(sprintId)
    ids.forEach((id) => {
      const row = this._backlogRow(id)
      if (row && list) this._adoptIntoSprint(row, list)
    })
    if (this.hasSelectAllTarget) this.selectAllTarget.checked = false
    this._syncBulkBar()
    this._refreshCounters()
    showFlash("notice", data.message)
  }

  async removeOne(event) {
    const row = event.currentTarget.closest(".planning-row")
    const id = event.currentTarget.dataset.ticketId

    const data = await this._move([id], "")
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

    const data = await this._move([ticketId], targetSprintId)
    if (!data) {
      // Revert: put the row back where it came from.
      const siblings = evt.from.querySelectorAll(".planning-row")
      const anchor = siblings[evt.oldIndex]
      anchor ? evt.from.insertBefore(evt.item, anchor) : evt.from.appendChild(evt.item)
      return
    }

    this._normalizeRow(evt.item, targetSprintId !== "")
    evt.to.querySelector(".planning-drop-hint")?.remove()
    this._syncBulkBar()
    this._refreshCounters()
    showFlash("notice", data.message)
  }

  // --- shared helpers ------------------------------------------------------

  async _move(ticketIds, sprintId) {
    const body = new FormData()
    ticketIds.forEach((id) => body.append("ticket_ids[]", id))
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

  _selectedIds() {
    return this.checkboxTargets.filter((box) => box.checked).map((box) => box.dataset.ticketId)
  }

  _backlogRow(ticketId) {
    return this.hasBacklogTarget
      ? this.backlogTarget.querySelector(`.planning-row[data-ticket-id="${ticketId}"]`)
      : null
  }

  _sprintListFor(sprintId) {
    return this.sprintListTargets.find((el) => el.dataset.sprintId === String(sprintId))
  }

  _adoptIntoSprint(row, list) {
    this._normalizeRow(row, true)
    list.querySelector(".planning-drop-hint")?.remove()
    list.prepend(row)
  }

  _adoptIntoBacklog(row) {
    if (!this.hasBacklogTarget) { row.remove(); return }
    this._normalizeRow(row, false)
    row.classList.add("bg-blue-50")
    setTimeout(() => row.classList.remove("bg-blue-50"), 1500)
    this.backlogTarget.prepend(row)
  }

  // Swap row chrome when it changes panes: rows carry both controls
  // (checkbox + remove button) and we toggle `hidden` on them.
  _normalizeRow(row, intoSprint) {
    const checkbox = row.querySelector(".planning-checkbox")
    const removeBtn = row.querySelector(".planning-remove")
    if (checkbox) {
      checkbox.checked = false
      checkbox.classList.toggle("hidden", intoSprint)
    }
    removeBtn?.classList.toggle("hidden", !intoSprint)
  }

  _syncBulkBar() {
    if (!this.hasBulkBarTarget) return

    const count = this._selectedIds().length
    this.bulkBarTarget.classList.toggle("hidden", count === 0)
    this.bulkBarTarget.classList.toggle("flex", count > 0)
    if (this.hasCountTarget) this.countTarget.textContent = count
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
