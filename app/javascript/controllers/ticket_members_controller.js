import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline assignee / collaborator pickers on the ticket show page. Each
// picker sits alongside its own `dropdown` controller instance (button +
// .dropdown-menu) — mirrors ticket_state_controller's inline-PUT pattern.
// Assignee is single-select (one PUT per pick); collaborators is
// multi-select (each toggle PUTs the full resulting id set).
export default class extends Controller {
  static targets = ["assigneeLabel", "collaboratorLabel"]
  static values  = { assigneeUrl: String, collaboratorsUrl: String }

  async selectAssignee(event) {
    const item   = event.currentTarget
    const userId = item.dataset.userId

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[assignee_id]", userId)
    body.append("_method", "put")

    const data = await this._put(this.assigneeUrlValue, body)
    if (!data) return

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el === item)
    })
    this.assigneeLabelTarget.innerHTML = item.innerHTML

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

    const labels = selected.map((el) => el.dataset.userLabel)
    this.collaboratorLabelTarget.textContent = labels.length
      ? labels.join(", ")
      : this.collaboratorLabelTarget.dataset.placeholder || ""

    showFlash("notice", data.message)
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
