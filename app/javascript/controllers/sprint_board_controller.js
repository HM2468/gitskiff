import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import Sortable from "sortablejs"
import { showFlash } from "flash"

export default class extends Controller {
  static targets = ["column", "card"]
  static values = { sprintId: Number, failure: String, reject: String, resolve: String }

  connect() {
    this.sortables = this.columnTargets.map((column) => Sortable.create(column, {
      group: "sprint-board-phases",
      sort: false,
      draggable: '[data-movable="true"]',
      // The whole card is the drag surface (Sortable's default `ignore` keeps the
      // title link from becoming the native drag source). The ⋮ menu and its
      // items keep their own click handling and never start a drag.
      filter: '[data-controller~="dropdown"]',
      preventOnFilter: false,
      onStart: ({ item }) => {
        this.draggedCard = item
        this.originalNext = item.nextElementSibling
      },
      onMove: ({ to }) => {
        this.clearDropHighlight()
        to.closest("section").classList.add("ring-2", "ring-sky-300")
        return !this.pending
      },
      onEnd: ({ item, from, to }) => {
        this.clearDropHighlight()
        if (from !== to) {
          const next = this.originalNext?.parentElement === from ? this.originalNext : null
          from.insertBefore(item, next)
        }
        this.draggedCard = null
        this.originalNext = null
        if (from !== to) this.move(item, to)
      }
    }))
  }

  disconnect() {
    this.sortables.forEach((sortable) => sortable.destroy())
    this.resolveConfirmation?.(false)
    this.request?.abort()
  }

  clearDropHighlight() {
    this.columnTargets.forEach((column) => column.closest("section").classList.remove("ring-2", "ring-sky-300"))
  }

  cardTargetConnected(card) {
    // Sortable temporarily reparents the live card while the pointer is down.
    // Only reconcile its column from server state outside that drag.
    if (this.draggedCard) return

    const column = this.columnTargets.find((target) => target.dataset.phase === card.dataset.phase)
    if (column && card.parentElement !== column) column.append(card)
    this.refreshEmptyColumns()
  }

  selectPhase(event) {
    const option = event.currentTarget
    const column = this.columnTargets.find((target) => target.dataset.phase === option.dataset.phase)
    if (column) this.move(option.closest("[data-ticket-id]"), column)
  }

  async move(card, column) {
    const phase = column.dataset.phase
    if (this.pending || phase === card.dataset.phase) return

    this.pending = true
    this.sortables.forEach((sortable) => sortable.option("disabled", true))
    const children = Number(card.dataset.openChildren)
    const message = phase === "rejected" ? this.rejectValue :
      phase === "resolved" && children > 0 ? this.resolveValue.replace("%{count}", children) : null

    try {
      if (message && !(await this.confirmMove(message))) return
      this.request = new AbortController()
      const response = await fetch(card.dataset.phaseUrl, {
        method: "PATCH",
        signal: this.request.signal,
        headers: {
          Accept: "text/vnd.turbo-stream.html, application/json",
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content
        },
        body: JSON.stringify({
          sprint_id: this.sprintIdValue,
          state_id: card.dataset.stateId,
          phase,
          confirmed: Boolean(message),
          confirmed_children: children
        })
      })
      if (!response.ok) {
        const data = await response.json().catch(() => ({}))
        if (response.status === 409) {
          const detail = data.error || this.failureValue
          document.addEventListener("turbo:load", () => showFlash("alert", detail), { once: true })
          Turbo.visit(window.location.href, { action: "replace" })
        } else {
          showFlash("alert", data.error || this.failureValue)
        }
        return
      }
      if (!response.headers.get("Content-Type")?.includes("text/vnd.turbo-stream.html")) throw new Error("Expected a Turbo Stream")
      Turbo.renderStreamMessage(await response.text())
    } catch (error) {
      if (error.name !== "AbortError") showFlash("alert", this.failureValue)
    } finally {
      this.request = null
      this.pending = false
      this.sortables.forEach((sortable) => sortable.option("disabled", false))
    }
  }

  refreshEmptyColumns() {
    this.columnTargets.forEach((column) => {
      column.parentElement.querySelector("[data-empty-phase]").classList.toggle("hidden", column.children.length > 0)
    })
  }

  confirmMove(message) {
    const dialog = this.element.querySelector("dialog")
    dialog.querySelector("p").textContent = message
    return new Promise((resolve) => {
      this.resolveConfirmation = resolve
      dialog.addEventListener("close", () => {
        this.resolveConfirmation = null
        resolve(false)
      }, { once: true })
      dialog.showModal()
      dialog.querySelector("button").focus()
    })
  }

  confirm() {
    this.resolveConfirmation?.(true)
  }
}
