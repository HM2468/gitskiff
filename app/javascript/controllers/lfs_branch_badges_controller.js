import { Controller } from "@hotwired/stimulus"

// Toggles the visibility of extra branch badges on an LFS file row.
// Badges outside the default visible set carry Tailwind's `!hidden`
// (important-forcing) class — plain `hidden` loses to the badges' own
// `inline-flex` display utility since both have equal specificity and
// `inline-flex` sorts later in the compiled stylesheet. The "+N" button
// expands/collapses them.
export default class extends Controller {
  static targets = ["extra", "toggle"]

  toggle() {
    const collapsed = this.extraTargets[0]?.classList.contains("!hidden")
    this.extraTargets.forEach((el) => el.classList.toggle("!hidden", !collapsed))
    if (this.hasToggleTarget) this.toggleTarget.classList.add("hidden")
  }
}
