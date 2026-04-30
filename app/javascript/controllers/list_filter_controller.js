import { Controller } from "@hotwired/stimulus"

// Filters <li> items in a target list by text content as the user types.
// Usage:
//   data-controller="list-filter"
//   data-list-filter-target="input"   on the <input>
//   data-list-filter-target="list"    on the <ul> containing <li> items
export default class extends Controller {
  static targets = ["input", "list"]

  filter() {
    const q = this.inputTarget.value.toLowerCase()
    this.listTarget.querySelectorAll("li").forEach(li => {
      li.hidden = q.length > 0 && !li.textContent.toLowerCase().includes(q)
    })
  }
}
