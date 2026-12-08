import { Controller } from "@hotwired/stimulus"

// Handles file-tree → single-file diff navigation on the compare page.
export default class extends Controller {
  static targets = ["toolbar", "filesPanel", "singleFile", "allFiles"]
  static values  = { diffsUrl: String }

  connect() {
    const pane = this.element.closest(".gs-workspace-content")
    const prHeader = pane?.querySelector("#pr-page-head")
    if (!pane) return

    // Sticky offsets are relative to the scrolling pane. Only sizes matter,
    // including when the folding repository header gives the pane more room.
    const measure = () => {
      this.element.style.setProperty("--compare-pane-height", `${pane.clientHeight}px`)
      this.element.style.setProperty("--compare-pr-height", `${prHeader?.offsetHeight || 0}px`)
      this.element.style.setProperty("--compare-toolbar-height", `${this.toolbarTarget.offsetHeight}px`)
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
      content.innerHTML = '<div class="py-8 text-center text-sm text-red-400">Failed to load diff.</div>'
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
    // Keep the files panel visible — do not switch sidebar tab
  }

  _showAllFiles() {
    this.singleFileTarget.classList.add("hidden")
    this.allFilesTarget.classList.remove("hidden")
  }
}
