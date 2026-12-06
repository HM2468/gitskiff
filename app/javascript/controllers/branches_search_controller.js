import { Controller } from "@hotwired/stimulus"

// Branches page search (repos/branches): the form carries a hidden `tab`
// field. A query searches every tab at once ("all"); an empty box returns to
// the tab the page was opened on. The search box (shared/_search_form) does
// the debouncing, announces the query as `search-box:search` and submits the
// form right after this ran.
export default class extends Controller {
  search(event) {
    const tabField = this.element.querySelector('[name="tab"]')
    tabField.value = event.detail.query ? "all" : tabField.defaultValue
  }
}
