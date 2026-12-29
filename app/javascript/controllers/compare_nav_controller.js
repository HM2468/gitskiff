import { Controller } from "@hotwired/stimulus"

// Handles file-tree → single-file diff navigation on the compare page.
export default class extends Controller {
  static targets = ["toolbar", "filesPanel", "singleFile", "allFiles", "showAll"]
  static values = { diffsUrl: String, loadFailedMessage: String }

  connect() {
    // The nearest scrolling pane: the layout's <main>, or the commit page's own
    const pane = this.element.closest("[data-collapsing-header-target~='scroller'], .gs-workspace-content")
    const prHeader = pane?.querySelector("#pr-page-head")
    if (!pane) return

    // Sticky offsets are relative to the scrolling pane. Only sizes matter,
    // including when the folding repository header gives the pane more room.
    // The pane's height changes on every frame of that fold, so the values
    // go onto the two sticky elements that read them, never onto this root:
    // a custom property set here would restyle every diff row each frame and
    // drop frames of the fold (collapsing_header_controller).
    const sidebar = this.element.querySelector("#compare-sidebar")
    const set = (el, name, value) => {
      if (el && el.style.getPropertyValue(name) !== value) el.style.setProperty(name, value)
    }
    const measure = () => {
      const prHeight = `${prHeader?.offsetHeight || 0}px`
      set(this.toolbarTarget, "--compare-pr-height", prHeight)
      set(sidebar, "--compare-pr-height", prHeight)
      set(sidebar, "--compare-toolbar-height", `${this.toolbarTarget.offsetHeight}px`)
      set(sidebar, "--compare-pane-height", `${pane.clientHeight}px`)
    }
    this.observer = new ResizeObserver(measure)
    for (const el of [pane, this.toolbarTarget, prHeader].filter(Boolean)) this.observer.observe(el)
    measure()
  }

  disconnect() {
    this.observer?.disconnect()
    this.fileRequest?.abort()
  }

  // Called when a file link in the tree is clicked
  async navigate(event) {
    event.preventDefault()

    const path = event.currentTarget.dataset.filePath
    if (!path) return

    this.fileRequest?.abort()
    const request = new AbortController()
    this.fileRequest = request

    // Show loading state
    const content = document.getElementById("compare-single-file-content")
    content.innerHTML = '<div class="py-8 text-center text-sm text-gray-400">Loading…</div>'
    this._showSingleFile()

    try {
      const url = new URL(this.diffsUrlValue, location.href)
      url.searchParams.set("path", path)
      const resp = await fetch(url, { signal: request.signal, headers: { Accept: "application/json" } })
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
      const data = await resp.json()
      content.innerHTML = data.html || ""
    } catch (_e) {
      if (request.signal.aborted) return
      content.innerHTML = `<div class="py-8 text-center text-sm text-red-400">${this.loadFailedMessageValue}</div>`
    }
  }

  // "Show all files" button
  showAll(event) {
    event.preventDefault()
    this.fileRequest?.abort()
    this._showAllFiles()
  }

  _showSingleFile() {
    this.singleFileTarget.classList.remove("hidden")
    this.allFilesTarget.classList.add("hidden")
    this.showAllTarget.classList.remove("hidden")
    // Keep the files panel visible — do not switch sidebar tab
  }

  _showAllFiles() {
    this.singleFileTarget.classList.add("hidden")
    this.allFilesTarget.classList.remove("hidden")
    this.showAllTarget.classList.add("hidden")
  }
}
