import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline ticket priority switcher on the ticket show page. Sits alongside
// the shared `dropdown` controller (button + .dropdown-menu); picking an
// item PUTs the new priority level (tickets.priority_id stores the
// TicketPriority#level, not its row id) and updates the trigger's
// label/dot optimistically — mirrors ticket_state_controller.
let ticketPriorityInstanceCount = 0

export default class extends Controller {
  static targets = ["label", "dot"]
  static values  = { url: String }

  connect() {
    // Assign unique ID to this instance. Portal mode moves the menu to
    // <body>, detaching it from `this.element`, so the ID must live on the
    // menu itself (not the wrapper) for closest() to find it after the move.
    this.instanceId = ++ticketPriorityInstanceCount
    this.element.querySelector("[data-dropdown-target='menu']")?.setAttribute("data-ticket-priority-instance-id", this.instanceId)

    // Listen at document level for buttons that belong to this instance
    this._globalClickHandler = this._handleGlobalClick.bind(this)
    document.addEventListener("click", this._globalClickHandler)
  }

  disconnect() {
    document.removeEventListener("click", this._globalClickHandler)
  }

  _handleGlobalClick(event) {
    const button = event.target.closest("[data-action*='ticket-priority#select']")
    if (!button) return

    // If the button is still inside this.element, portal mode never moved
    // it — Stimulus's own data-action dispatch already handles the click,
    // so bail out here to avoid calling select twice.
    if (this.element.contains(button)) return

    // Find the nearest wrapper that has our instance ID
    const instanceId = button.closest("[data-ticket-priority-instance-id]")?.dataset.ticketPriorityInstanceId
    if (instanceId != this.instanceId) return

    this.select({ currentTarget: button })
  }

  async selectWithDetail({priorityLevel, color, text}) {
    const menu = this.element.querySelector("[data-dropdown-target='menu']")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[priority_id]", priorityLevel)
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      },
      body
    })

    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || "Failed to update ticket priority.")
      return
    }

    this.dotTarget.style.backgroundColor = color
    this.labelTarget.textContent = text

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el.dataset.ticketPriorityLevel === priorityLevel)
    })

    showFlash("notice", data.message)
  }

  async select(event) {
    const item          = event.currentTarget
    const priorityLevel = item.dataset.priorityLevel || item.dataset.ticketPriorityLevel
    const color         = item.dataset.color || item.dataset.priorityColor
    const text          = item.textContent.trim()

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[priority_id]", priorityLevel)
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      },
      body
    })

    const data = await resp.json().catch(() => ({}))

    if (!resp.ok) {
      showFlash("alert", data.error || "Failed to update ticket priority.")
      return
    }

    this.dotTarget.style.backgroundColor = color
    this.labelTarget.textContent = text

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })

    showFlash("notice", data.message)
  }
}
