import { Controller } from "@hotwired/stimulus"

// Filters the rows of its list target as the user types. The search box
// (search_box_controller) does the debouncing and announces each query as
// `search-box:search`. The rows are the elements of the list that carry
// data-search — matched by it, as a flyout menu's tabs are by their label and
// path — or else its <li>s, matched by their text (a dropdown's list). Usage:
//   data-controller="list-filter"
//   data-action="search-box:search->list-filter#filter"
//   data-list-filter-target="list"    on the element holding the rows
//   data-list-filter-target="empty"   (optional) a line shown while a query
//                                      leaves no row, hidden again otherwise
export default class extends Controller {
  static targets = ["list", "empty"]

  filter(event) {
    const q = (event.detail?.query || "").trim().toLowerCase()
    const list = this.listTarget
    const labelled = list.querySelectorAll("[data-search]")
    const rows = labelled.length > 0 ? labelled : list.querySelectorAll("li")
    let shown = 0

    // The hidden class, not the attribute: a row that is a flex container
    // (a flyout menu's tab) keeps its display under the attribute
    for (const row of rows) {
      const haystack = (row.dataset.search ?? row.textContent).toLowerCase()
      const matches = q.length === 0 || haystack.includes(q)
      row.classList.toggle("hidden", !matches)
      if (matches) shown++
    }
    if (this.hasEmptyTarget) this.emptyTarget.hidden = q.length === 0 || shown > 0
  }
}
