import { Controller } from "@hotwired/stimulus"

// Loader for compare page (commits sidebar panel + diff files area) and other
// paginated JSON endpoints. Supports two trigger modes:
// - sentinel target: auto-loads via IntersectionObserver (infinite scroll)
// - button target: loads on click (see #load action)
//
// data-compare-loader-url-value        — paginated JSON endpoint
// data-compare-loader-has-more-value   — whether a next page exists
// data-compare-loader-container-value  — CSS selector of the container to append HTML into
// data-compare-loader-scroll-root-value — CSS selector of the scrollable root (optional;
//                                         omit for page scroll, set for overflow containers)
export default class extends Controller {
  static targets = ["sentinel", "button", "retry"]
  static values  = {
    url:        String,
    page:       { type: Number, default: 2 },
    hasMore:    { type: Boolean, default: false },
    container:  String,
    scrollRoot: { type: String, default: "" },
  }

  connect() {
    if (!this.hasMoreValue || !this.hasSentinelTarget) return
    this._setupObserver()
  }

  disconnect() {
    this._observer?.disconnect()
  }

  load() {
    if (this.hasButtonTarget) {
      this.buttonTarget.disabled = true
      this.buttonTarget.classList.add("opacity-50", "pointer-events-none")
    }
    this._loadNext()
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
    if (this._loading) return
    this._loading = true
    if (this.hasRetryTarget) this.retryTarget.hidden = true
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

      if (!this.hasMoreValue) {
        if (this.hasSentinelTarget) this.sentinelTarget.remove()
        if (this.hasButtonTarget) this.buttonTarget.remove()
      } else if (this.hasSentinelTarget) {
        this._observer.unobserve(this.sentinelTarget)
        this._observer.observe(this.sentinelTarget)
      } else if (this.hasButtonTarget) {
        this.buttonTarget.disabled = false
        this.buttonTarget.classList.remove("opacity-50", "pointer-events-none")
      }
    } catch (_e) {
      if (this.hasRetryTarget) this.retryTarget.hidden = false
      if (this.hasButtonTarget) {
        this.buttonTarget.disabled = false
        this.buttonTarget.classList.remove("opacity-50", "pointer-events-none")
      }
    } finally {
      this._loading = false
    }
  }
}
