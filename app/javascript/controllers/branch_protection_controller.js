import { Controller } from "@hotwired/stimulus"

// Conditional show/hide for the branch protection policy form:
// - status-check sub-options only show when status checks are required
// - member inputs only show for the selected_users permission
// The merge gates stay editable whatever "require pull request" says: the
// server enforces each of them on its own.
export default class extends Controller {
  static targets = [
    "targetType",
    "patternField",
    "pushPermission",
    "pusherMembersField",
    "mergePermission",
    "mergerMembersField",
    "approvalCountField",
    "requireStatusChecks",
    "statusChecksPanel",
  ]

  connect() {
    this.refresh()
  }

  refresh() {
    this._toggle(this.pusherMembersFieldTarget, this.pushPermissionTarget.value === "selected_users")
    this._toggle(this.mergerMembersFieldTarget, this.mergePermissionTarget.value === "selected_users")

    this._toggle(this.statusChecksPanelTarget, this.requireStatusChecksTarget.checked)

    // The "default" target type matches every branch — no pattern needed.
    const needsPattern = this.targetTypeTarget.value !== "default"
    this._toggle(this.patternFieldTarget, needsPattern)
    const patternInput = this.patternFieldTarget.querySelector("input")
    if (patternInput) patternInput.required = needsPattern
  }

  _toggle(el, show) {
    el.classList.toggle("hidden", !show)
  }
}
