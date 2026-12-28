import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["rows", "button", "error"]
  static values = { url: String, cursor: String }

  async loadMore() {
    const button = this.buttonTarget
    if (button.disabled || !this.cursorValue) return

    button.disabled = true
    this.errorTarget.hidden = true
    this.rowsTarget.setAttribute("aria-busy", "true")
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("cursor", this.cursorValue)

    try {
      const response = await fetch(url, {
        headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" },
      })
      const hasMore = response.headers.get("X-Commit-Graph-Has-More")
      const nextCursor = response.headers.get("X-Commit-Graph-Next-Cursor")
      if (!response.ok || response.redirected || (hasMore !== "false" && !(hasMore === "true" && nextCursor))) {
        throw new Error("Could not load the next commit graph page")
      }

      this.rowsTarget.insertAdjacentHTML("beforeend", await response.text())
      this.cursorValue = hasMore === "true" ? nextCursor : ""
      if (!this.cursorValue) button.remove()
    } catch {
      this.errorTarget.hidden = false
    } finally {
      button.disabled = false
      this.rowsTarget.removeAttribute("aria-busy")
    }
  }
}
