import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Resolve / unresolve a diff-position comment thread, and collapse/expand
// its body (code context + notes + reply box) via the header chevron.
// Resolved threads start collapsed; any thread can be toggled by the
// chevron regardless of resolved state (see _conversation.html.erb and
// _diff_thread.html.erb).
export default class extends Controller {
  static targets = [
    "collapsible", "collapseIcon",
    "resolvedBadge", "resolvedByText", "resolveBtn", "unresolveBtn"
  ]
  static values = {
    resolved: Boolean,
    resolveUrl: String,
    unresolveUrl: String,
    // e.g. "Resolved by %{name}" — %{name} is swapped in client-side once we
    // know who just resolved it (see #applyState).
    resolvedByTemplate: String,
    failedMessage: String
  }

  // Re-synced on every connect (not just on first render) because Turbo
  // Drive can restore a cached DOM snapshot from before the last
  // resolve/unresolve — without this, the resolve button and the "Resolved"
  // badge can both be visible at once until the user interacts again.
  connect() {
    this.#syncVisibility(this.resolvedValue)
    if (this.resolvedValue) this.#setCollapsed(true)
  }

  toggleCollapse() {
    this.#setCollapsed(!this.collapsibleTarget.classList.contains("hidden"))
  }

  resolve(event)   { this.#post(this.resolveUrlValue, event) }
  unresolve(event) { this.#post(this.unresolveUrlValue, event) }

  async #post(url, event) {
    const button = event.currentTarget
    button.disabled = true

    try {
      const resp = await fetch(url, {
        method: "PATCH",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
          "Accept": "application/json"
        }
      })
      const data = await resp.json().catch(() => ({}))

      if (!resp.ok) {
        showFlash("alert", data.message || this.failedMessageValue)
        button.disabled = false
        return
      }

      this.#applyState(data.resolved_state, data.resolved_user)
    } catch {
      showFlash("alert", this.failedMessageValue)
      button.disabled = false
    }
  }

  #applyState(resolved, resolvedUser) {
    this.resolvedValue = resolved
    this.#setCollapsed(resolved)

    if (resolved && resolvedUser?.name && this.hasResolvedByTextTarget && this.resolvedByTemplateValue) {
      this.resolvedByTextTarget.textContent = this.resolvedByTemplateValue.replace("%{name}", resolvedUser.name)
    }
    this.#syncVisibility(resolved)
  }

  // resolveBtn / unresolveBtn / resolvedBadge are mutually exclusive —
  // exactly one of {resolveBtn} and {unresolveBtn + resolvedBadge} is visible.
  #syncVisibility(resolved) {
    if (this.hasResolvedBadgeTarget) this.resolvedBadgeTarget.classList.toggle("hidden", !resolved)
    if (this.hasResolveBtnTarget) {
      this.resolveBtnTarget.classList.toggle("hidden", resolved)
      this.resolveBtnTarget.disabled = false
    }
    if (this.hasUnresolveBtnTarget) {
      this.unresolveBtnTarget.classList.toggle("hidden", !resolved)
      this.unresolveBtnTarget.disabled = false
    }
  }

  #setCollapsed(collapsed) {
    if (this.hasCollapsibleTarget) this.collapsibleTarget.classList.toggle("hidden", collapsed)
    if (this.hasCollapseIconTarget) this.collapseIconTarget.classList.toggle("-rotate-90", collapsed)
  }
}
