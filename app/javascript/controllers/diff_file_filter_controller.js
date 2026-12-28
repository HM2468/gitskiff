import { Controller } from "@hotwired/stimulus"

// Filters the file tree of a commit or compare page as the search box above
// it (search-box controller) announces a query: file links whose path or
// name matches stay, folders without a matching file are hidden, and a query
// opens the folders it keeps. The tree is the `list` target.
//   data-controller="diff-file-filter"
//   data-action="search-box:search->diff-file-filter#filter"
//   data-diff-file-filter-target="list"   on the tree container
export default class extends Controller {
  static targets = ["list"]

  filter(event) {
    const query = (event.detail?.query || "").toLowerCase()
    const list = this.listTarget
    const items = list.querySelectorAll("a.compare-file-item")
    const dirs = list.querySelectorAll(".compare-file-dir")

    if (query === "") {
      for (const el of items) el.style.display = ""
      for (const el of dirs) el.style.display = ""
      return
    }
    // Show/hide file links; show parent dirs if any child matches
    for (const el of items) {
      el.style.display =
        el.title?.toLowerCase().includes(query) || el.textContent.toLowerCase().includes(query) ? "" : "none"
    }
    for (const dir of dirs) {
      const hasVisible = dir.querySelector("a.compare-file-item:not([style*='none'])")
      dir.style.display = hasVisible ? "" : "none"
      if (hasVisible) dir.querySelector(".dir-children")?.classList.remove("hidden")
    }
  }
}
