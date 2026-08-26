import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline ticket priority switcher on the ticket show page. Sits alongside
// the shared `dropdown` controller (button + .dropdown-menu); picking an
// item PUTs the new priority level (tickets.priority_id stores the
// TicketPriority#level, not its row id) and updates the trigger's
// label/dot optimistically — mirrors ticket_state_controller.
export default class extends Controller {
  static targets = ["label", "dot"]
  static values  = { url: String }

  async select(event) {
    const item          = event.currentTarget
    const priorityLevel = item.dataset.priorityLevel
    const color         = item.dataset.color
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
