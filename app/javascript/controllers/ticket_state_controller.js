import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline ticket state switcher on the ticket show page. Sits alongside the
// shared `dropdown` controller (button + .dropdown-menu); picking an item
// PUTs the new state_id and updates the trigger's label/dot optimistically.
let ticketStateInstanceCount = 0

export default class extends Controller {
  static targets = ["label", "dot"]
  static values = { url: String, failedMessage: String }

  connect() {
    // Assign unique ID to this instance. Portal mode moves the menu to
    // <body>, detaching it from `this.element`, so the ID must live on the
    // menu itself (not the wrapper) for closest() to find it after the move.
    this.instanceId = ++ticketStateInstanceCount
    this.element
      .querySelector("[data-dropdown-target='menu']")
      ?.setAttribute("data-ticket-state-instance-id", this.instanceId)

    // Listen at document level for buttons that belong to this instance
    this._globalClickHandler = this._handleGlobalClick.bind(this)
    document.addEventListener("click", this._globalClickHandler)
  }

  disconnect() {
    document.removeEventListener("click", this._globalClickHandler)
  }

  _handleGlobalClick(event) {
    const button = event.target.closest("[data-action*='ticket-state#select']")
    if (!button) return

    // If the button is still inside this.element, portal mode never moved
    // it — Stimulus's own data-action dispatch already handles the click,
    // so bail out here to avoid calling select twice.
    if (this.element.contains(button)) return

    // Find the nearest wrapper that has our instance ID
    const instanceId = button.closest("[data-ticket-state-instance-id]")?.dataset.ticketStateInstanceId
    if (Number(instanceId) !== this.instanceId) return

    this.select({ currentTarget: button })
  }

  async selectWithDetail({ stateId, color, text }) {
    const menu = this.element.querySelector("[data-dropdown-target='menu']")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[state_id]", stateId)
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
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
      return
    }

    this.dotTarget.style.backgroundColor = color
    this.labelTarget.textContent = text

    menu?.querySelectorAll(".dropdown-item").forEach((el) => {
      el.classList.toggle("selected", el.dataset.ticketStateId === stateId)
    })

    showFlash("notice", data.message)
  }

  async select(event) {
    const item = event.currentTarget
    const stateId = item.dataset.stateId || item.dataset.ticketStateId
    const color = item.dataset.color || item.dataset.stateColor
    const text = item.textContent.trim()

    const menu = item.closest(".dropdown-menu")
    menu?.classList.add("hidden")

    const body = new FormData()
    body.append("ticket[state_id]", stateId)
    body.append("_method", "put")

    const resp = await fetch(this.urlValue, {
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
