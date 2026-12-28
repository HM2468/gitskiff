import { Controller } from "@hotwired/stimulus"

// Code view (repos/blobs/show): VS Code style line selection and word wrap.
// Click a line number to select it (URL #L12), shift-click to extend the
// range (#L12-L20); a selection from the URL is applied and scrolled into
// view on load. Word wrap is remembered per browser. Rows come from
// Rouge::Formatters::GitskiffHTML: .code-line#LC<n> > a.code-ln[data-line].
const WRAP_KEY = "gitskiff:code-view-wrap"

export default class extends Controller {
  static targets = ["scroller", "wrapToggle"]

  connect() {
    this.selected = []
    this.anchor = null
    this.onClick = this.onClick.bind(this)
    this.onHashChange = () => this.selectFromHash({ scroll: true })
    this.scrollerTarget.addEventListener("click", this.onClick)
    window.addEventListener("hashchange", this.onHashChange)
    this.applyWrap(localStorage.getItem(WRAP_KEY) === "1")
    this.selectFromHash({ scroll: true })
  }

  disconnect() {
    this.scrollerTarget.removeEventListener("click", this.onClick)
    window.removeEventListener("hashchange", this.onHashChange)
  }

  toggleWrap() {
    const wrapped = !this.element.classList.contains("is-wrapped")
    localStorage.setItem(WRAP_KEY, wrapped ? "1" : "0")
    this.applyWrap(wrapped)
  }

  applyWrap(wrapped) {
    this.element.classList.toggle("is-wrapped", wrapped)
    if (this.hasWrapToggleTarget) this.wrapToggleTarget.setAttribute("aria-pressed", String(wrapped))
  }

  onClick(event) {
    const number = event.target.closest(".code-ln")
    if (!number) return
    event.preventDefault()
    const line = Number(number.dataset.line)
    let [from, to] = [line, line]
    if (event.shiftKey && this.anchor) [from, to] = [Math.min(this.anchor, line), Math.max(this.anchor, line)]
    else this.anchor = line
    this.select(from, to)
    // replaceState: no jump, no history entry per click
    history.replaceState(history.state, "", from === to ? `#L${from}` : `#L${from}-L${to}`)
  }

  selectFromHash({ scroll }) {
    const match = window.location.hash.match(/^#L(\d+)(?:-L(\d+))?$/)
    if (!match) return this.select(0, -1)
    const from = Number(match[1])
    const to = match[2] ? Math.max(from, Number(match[2])) : from
    this.anchor = from
    this.select(from, to)
    if (scroll) this.scrollToLine(from)
  }

  select(from, to) {
    this.selected.forEach((row) => row.classList.remove("is-selected"))
    this.selected = []
    for (let line = from; line <= to; line++) {
      const row = document.getElementById(`LC${line}`)
      if (!row) break
      row.classList.add("is-selected")
      this.selected.push(row)
    }
  }

  // Rows are display: contents (grid cells), so scroll their code cell
  scrollToLine(line) {
    const cell = document.getElementById(`LC${line}`)?.querySelector(".code-lc")
    cell?.scrollIntoView({ block: "center" })
  }
}
