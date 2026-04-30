import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "item", "results", "defaultList"]
  static values  = { url: String, delay: { type: Number, default: 250 } }

  connect() {
    this._timer = null
  }

  search() {
    clearTimeout(this._timer)
    const q = this.inputTarget.value.trim()

    if (!q) {
      this._restore()
      return
    }

    // instant title filter
    const lower = q.toLowerCase()
    this.itemTargets.forEach(item => {
      item.hidden = !item.dataset.name.includes(lower)
    })

    // deferred content search via Turbo Stream
    this._timer = setTimeout(() => this._fetchContent(q), this.delayValue)
  }

  async _fetchContent(q) {
    try {
      const resp = await fetch(
        `${this.urlValue}?q=${encodeURIComponent(q)}`,
        { headers: { Accept: "text/vnd.turbo-stream.html" } }
      )
      if (resp.ok) Turbo.renderStreamMessage(await resp.text())
    } catch (_) {}
  }

  _restore() {
    if (this.hasDefaultListTarget && this.hasResultsTarget) {
      this.resultsTarget.innerHTML = this.defaultListTarget.innerHTML
    }
  }
}
