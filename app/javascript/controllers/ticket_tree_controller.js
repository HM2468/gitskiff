import { Controller } from "@hotwired/stimulus"

// Expand/collapse sub-tickets in the dashboard ticket list. The list itself
// only ever renders top-level tickets (parent_id 0); clicking a row's arrow
// lazy-loads its direct children via Teams::TicketsController#children and
// inserts them as sibling <tr> rows right after the parent, indented one
// level deeper. Rows fetched once are cached in the DOM (just hidden on
// collapse) so re-expanding doesn't re-fetch.
export default class extends Controller {
  static targets = ["row", "toggle"]

  toggle(event) {
    const button = event.currentTarget
    const row = button.closest("[data-ticket-tree-target='row']")
    const expanded = button.dataset.expanded === "true"

    if (expanded) {
      this._collapse(row, button)
    } else if (row.dataset.loaded === "true") {
      this._show(row, button)
    } else {
      this._load(row, button)
    }
  }

  async _load(row, button) {
    button.disabled = true

    const url = button.dataset.ticketChildrenUrlValue
    const resp = await fetch(url, { headers: { "Accept": "text/html" } })
    button.disabled = false
    if (!resp.ok) return

    const html = await resp.text()
    row.insertAdjacentHTML("afterend", html)
    row.dataset.loaded = "true"
    this._expand(row, button)
  }

  _expand(row, button) {
    button.dataset.expanded = "true"
    button.classList.add("rotate-90")
    this._directChildren(row).forEach((child) => child.classList.remove("hidden"))
  }

  _show(row, button) {
    this._expand(row, button)
  }

  _collapse(row, button) {
    button.dataset.expanded = "false"
    button.classList.remove("rotate-90")

    // Hide every descendant row (not just direct children), and collapse
    // any expanded toggles among them so re-expanding starts from scratch.
    this._descendantRows(row).forEach((descendant) => {
      descendant.classList.add("hidden")
      const toggle = descendant.querySelector("[data-ticket-tree-target='toggle']")
      if (toggle && toggle.dataset.expanded === "true") {
        toggle.dataset.expanded = "false"
        toggle.classList.remove("rotate-90")
      }
    })
  }

  _directChildren(row) {
    const depth = parseInt(row.dataset.depth, 10)
    const rows = []
    let sibling = row.nextElementSibling

    while (sibling && parseInt(sibling.dataset.depth, 10) > depth) {
      if (parseInt(sibling.dataset.depth, 10) === depth + 1) rows.push(sibling)
      sibling = sibling.nextElementSibling
    }

    return rows
  }

  _descendantRows(row) {
    const depth = parseInt(row.dataset.depth, 10)
    const rows = []
    let sibling = row.nextElementSibling

    while (sibling && parseInt(sibling.dataset.depth, 10) > depth) {
      rows.push(sibling)
      sibling = sibling.nextElementSibling
    }

    return rows
  }
}
