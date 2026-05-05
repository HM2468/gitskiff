import { Controller } from "@hotwired/stimulus"

// Handles file-tree → single-file diff navigation on the compare page.
export default class extends Controller {
  static targets = ["filesPanel", "singleFile", "allFiles"]
  static values  = { diffsUrl: String }

  // Called when a file link in the tree is clicked
  async navigate(event) {
    event.preventDefault()

    const path = event.currentTarget.dataset.filePath
    if (!path) return

    // Show loading state
    const content = document.getElementById("compare-single-file-content")
    content.innerHTML = '<div class="py-8 text-center text-sm text-gray-400">Loading…</div>'
    this._showSingleFile()

    try {
      const url = new URL(this.diffsUrlValue, location.href)
      url.searchParams.set("path", path)
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
      const data = await resp.json()
      content.innerHTML = data.html || ""
    } catch (_e) {
      content.innerHTML = '<div class="py-8 text-center text-sm text-red-400">Failed to load diff.</div>'
    }
  }

  // "Show all files" button
  showAll(event) {
    event.preventDefault()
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
