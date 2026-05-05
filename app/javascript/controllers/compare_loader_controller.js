import { Controller } from "@hotwired/stimulus"

// Infinite-scroll loader for compare page (commits sidebar panel + diff files area).
//
// data-compare-loader-url-value        — paginated JSON endpoint
// data-compare-loader-has-more-value   — whether a next page exists
// data-compare-loader-container-value  — CSS selector of the container to append HTML into
// data-compare-loader-scroll-root-value — CSS selector of the scrollable root (optional;
//                                         omit for page scroll, set for overflow containers)
export default class extends Controller {
  static targets = ["sentinel"]
  static values  = {
    url:        String,
    page:       { type: Number, default: 2 },
    hasMore:    { type: Boolean, default: false },
    container:  String,
    scrollRoot: { type: String, default: "" },
  }

  connect() {
    if (!this.hasMoreValue) return
    this._setupObserver()
  }

  disconnect() {
    this._observer?.disconnect()
  }

  _setupObserver() {
    const root = this.scrollRootValue
      ? document.querySelector(this.scrollRootValue)
      : null  // null = viewport

    this._observer = new IntersectionObserver(entries => {
      if (entries[0].isIntersecting && this.hasMoreValue && !this._loading) {
        this._loadNext()
      }
    }, { root, rootMargin: "100px" })

    if (this.hasSentinelTarget) this._observer.observe(this.sentinelTarget)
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
