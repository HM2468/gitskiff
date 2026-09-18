import { Controller } from "@hotwired/stimulus"

// Searchable sprint select dropdown (shared/sprints_select_list partial).
// Filters options locally by title plus the optional `status` value (set it
// from outside via data-sprints-select-status-value to narrow by status);
// picking an option updates the trigger label / hidden input (when present)
// and dispatches a `sprints-select:change` event with { id, title, status }.
export default class extends Controller {
  static targets = ["search", "option", "empty", "label", "input"]
  static values  = { status: { type: String, default: "" } }

  filter() {
    const query = this.hasSearchTarget ? this.searchTarget.value.trim().toLowerCase() : ""
    let visible = 0
    this.optionTargets.forEach((option) => {
      // The clear option ("No sprint") is always available.
      const miss = !option.dataset.clear &&
                   ((query !== "" && !option.dataset.title.toLowerCase().includes(query)) ||
                    (this.statusValue !== "" && option.dataset.status !== this.statusValue))
      option.classList.toggle("hidden", miss)
      if (!miss) visible++
    })
    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", visible > 0)
  }

  statusValueChanged() {
    this.filter()
  }

  select(event) {
    const option = event.currentTarget
    this.optionTargets.forEach((el) => el.classList.toggle("selected", el === option))
    if (this.hasLabelTarget) {
      this.labelTarget.textContent = option.dataset.title
      this.labelTarget.classList.toggle("text-gray-400", !option.dataset.id)
    }
    if (this.hasInputTarget) {
      this.inputTarget.value = option.dataset.id
      this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
    }
    option.closest(".dropdown-menu")?.classList.add("hidden")
    this.dispatch("change", {
      detail: { id: option.dataset.id, title: option.dataset.title, status: option.dataset.status }
    })
  }
}
