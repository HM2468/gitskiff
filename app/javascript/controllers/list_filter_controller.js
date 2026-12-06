import { Controller } from "@hotwired/stimulus"

// Filters <li> items in a target list by text content as the user types. The
// search box (search_box_controller) does the debouncing and announces each
// query as `search-box:search`. Usage:
//   data-controller="list-filter"
//   data-action="search-box:search->list-filter#filter"
//   data-list-filter-target="list"    on the <ul> containing <li> items
export default class extends Controller {
  static targets = ["list"]

  filter(event) {
    const q = (event.detail?.query || "").toLowerCase()
    this.listTarget.querySelectorAll("li").forEach(li => {
      li.hidden = q.length > 0 && !li.textContent.toLowerCase().includes(q)
    })
  }
}
