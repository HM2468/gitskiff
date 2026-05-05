import { Controller } from "@hotwired/stimulus"

// Infinite-scroll loader for compare page (commits panel and diff files area).
// data-compare-loader-url-value       — paginated JSON endpoint
// data-compare-loader-has-more-value  — whether a next page exists
// data-compare-loader-container-value — CSS selector of the container to append into
export default class extends Controller {
  static targets = ["sentinel"]
  static values  = {
    url:       String,
    page:      { type: Number, default: 2 },
    hasMore:   { type: Boolean, default: false },
    container: String,
  }

  connect() {
    if (!this.hasMoreValue) return
    this._observer = new IntersectionObserver(entries => {
      if (entries[0].isIntersecting && this.hasMoreValue && !this._loading) {
        this._loadNext()
      }
    }, { rootMargin: "200px" })
    if (this.hasSentinelTarget) this._observer.observe(this.sentinelTarget)
  }

  disconnect() {
    this._observer?.disconnect()
  }

  async _loadNext() {
    this._loading = true
    const url = new URL(this.urlValue, location.href)
    url.searchParams.set("page", this.pageValue)

    try {
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
      const data = await resp.json()

      if (data.html) {
        const container = document.querySelector(this.containerValue)
        if (container) container.insertAdjacentHTML("beforeend", data.html)
      }

      this.hasMoreValue = data.has_more
      this.pageValue    = data.next_page

      if (!this.hasMoreValue && this.hasSentinelTarget) {
        this.sentinelTarget.remove()
      }
    } catch (_e) {
      // silently ignore — user can scroll again to retry
    } finally {
      this._loading = false
    }
  }
}
