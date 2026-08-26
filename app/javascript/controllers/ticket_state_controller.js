import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline ticket state switcher on the ticket show page. Sits alongside the
// shared `dropdown` controller (button + .dropdown-menu); picking an item
// PUTs the new state_id and updates the trigger's label/dot optimistically.
export default class extends Controller {
  static targets = ["label", "dot"]
  static values  = { url: String }

  async select(event) {
    const item    = event.currentTarget
    const stateId = item.dataset.stateId
    const color   = item.dataset.color
    const text    = item.textContent.trim()

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[state_id]", stateId)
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
      showFlash("alert", data.error || "Failed to update ticket state.")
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
