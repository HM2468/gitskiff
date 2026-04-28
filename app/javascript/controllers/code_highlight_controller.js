// Code is highlighted server-side via Rouge; this controller handles
// line-number linking and optional line highlighting.
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this._highlightFromHash()
  }

  _highlightFromHash() {
    const match = window.location.hash.match(/^#L(\d+)(?:-L(\d+))?$/)
    if (!match) return
    const from = parseInt(match[1])
    const to   = match[2] ? parseInt(match[2]) : from
    this.element.querySelectorAll("tr").forEach((row, i) => {
      const line = i + 1
      row.classList.toggle("bg-yellow-50", line >= from && line <= to)
    })
  }
}
