import { Controller } from "@hotwired/stimulus"

// Conditional show/hide for the branch protection policy form:
// - approval strategy toggles between count and score inputs
// - status-check sub-options only show when status checks are required
// - the whole merge-gates panel dims when "require pull request" is off
// - member inputs only show for the selected_users permission
export default class extends Controller {
  static targets = [
    "targetType", "patternField",
    "pushPermission", "pusherMembersField",
    "mergePermission", "mergerMembersField",
    "approvalStrategy", "approvalCountField", "approvalScoreField",
    "requireStatusChecks", "statusChecksPanel",
    "requirePr", "gatesPanel"
  ]

  connect() {
    this.refresh()
  }

  refresh() {
    this._toggle(this.pusherMembersFieldTarget, this.pushPermissionTarget.value === "selected_users")
    this._toggle(this.mergerMembersFieldTarget, this.mergePermissionTarget.value === "selected_users")

    const score = this.approvalStrategyTarget.value === "score"
    this._toggle(this.approvalCountFieldTarget, !score)
    this._toggle(this.approvalScoreFieldTarget, score)

    this._toggle(this.statusChecksPanelTarget, this.requireStatusChecksTarget.checked)

    const gatesOn = this.requirePrTarget.checked
    this.gatesPanelTarget.classList.toggle("opacity-50", !gatesOn)
    this.gatesPanelTarget.classList.toggle("pointer-events-none", !gatesOn)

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
