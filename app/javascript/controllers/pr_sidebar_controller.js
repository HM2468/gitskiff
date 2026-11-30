import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Saves PR sidebar edits (reviewers / labels). Selections are multi-select:
// changes accumulate while the dropdown is open and are PATCHed as
// `pull_request[<field>]` only when the menu closes, then the page reloads so
// server-rendered state stays authoritative.
export default class extends Controller {
  static values = { url: String }

  connect() {
    this.pending = {}
    // Flush when any dropdown menu inside the sidebar closes (gains .hidden).
    this.observer = new MutationObserver((mutations) => {
      for (const m of mutations) {
        if (m.attributeName === "class" && m.target.classList.contains("hidden")) {
          this.flush()
          return
        }
      }
    })
    this.element.querySelectorAll('[data-dropdown-target="menu"]').forEach((menu) => {
      this.observer.observe(menu, { attributes: true, attributeFilter: ["class"] })
    })
    // Safety net: leaving the page with an open dropdown still saves.
    this.beforeUnload = () => this.flush({ sync: true })
    window.addEventListener("pagehide", this.beforeUnload)
  }

  disconnect() {
    this.observer?.disconnect()
    window.removeEventListener("pagehide", this.beforeUnload)
  }

  save(event) {
    const input = event.target
    const field = input.dataset.prSidebarField
    if (!field) return
    this.pending[field] = input.value
  }

  // × on a sidebar row (a reviewer, a label): drops that id from the field's
  // current set — the picker's hidden input — and saves at once, through the
  // same PATCH and reload as a picker change. The button carries the field
  // name (data-pr-sidebar-field) and the id (data-id).
  remove(event) {
    const btn   = event.currentTarget
    const field = btn.dataset.prSidebarField
    const input = this.element.querySelector(`[data-pr-sidebar-field="${field}"]`)
    if (!field || !input) return

    const ids = input.value.split(",").map(s => s.trim()).filter(v => v && v !== btn.dataset.id)
    this.pending[field] = ids.join(",")
    this.flush()
  }

  async flush({ sync = false } = {}) {
    const entries = Object.entries(this.pending)
    if (entries.length === 0) return
    this.pending = {}

    const body = new FormData()
    entries.forEach(([field, value]) => body.append(`pull_request[${field}]`, value))

    const resp = await fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
        "Accept": "application/json"
      },
      body,
      keepalive: sync
    })

    if (resp.ok) {
      window.location.reload()
    } else {
      const data = await resp.json().catch(() => ({}))
      showFlash("alert", data.error || resp.statusText)
    }
  }
}
