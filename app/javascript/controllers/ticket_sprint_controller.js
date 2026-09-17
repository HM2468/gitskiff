import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline sprint switcher on the ticket show page. Sits alongside the shared
// `dropdown` controller (button + .dropdown-menu); picking an item PUTs the
// new sprint_id (blank clears the assignment) and updates the trigger's
// label optimistically — mirrors ticket_state_controller.
export default class extends Controller {
  static targets = ["label"]
  static values  = { url: String }

  async select(event) {
    const item     = event.currentTarget
    const sprintId = item.dataset.sprintId || ""
    const text     = item.dataset.sprintTitle

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[sprint_id]", sprintId)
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
      showFlash("alert", data.error || "Failed to update ticket sprint.")
      return
    }

    this.labelTarget.textContent = text
    this.labelTarget.classList.toggle("text-gray-400", !sprintId)

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })

    showFlash("notice", data.message)
  }
}
