import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String }

  connect() {
    if (this.urlValue) this.loadBatch(0)
  }

  loadBatch(offset) {
    const url = this.urlValue + (this.urlValue.includes("?") ? "&" : "?") + `offset=${offset}`
    fetch(url, {
      headers: { "Accept": "application/json", "X-Requested-With": "XMLHttpRequest" }
    })
      .then(r => r.json())
      .then(data => {
        this.populate(data.logs_tree || {})
        if (data.has_more) this.loadBatch(offset + (data.limit || 25))
      })
      .catch(() => {})
  }

  populate(logsTree) {
    Object.entries(logsTree).forEach(([path, info]) => {
      const commit = info?.commit
      if (!commit) return

      const row = this.element.querySelector(`[data-path="${CSS.escape(path)}"]`)
      if (!row) return

      const msgEl  = row.querySelector(".logs-tree-commit")
      const timeEl = row.querySelector(".logs-tree-time")

      if (msgEl)  msgEl.textContent  = commit.title || ""
      if (timeEl) timeEl.textContent = this.timeAgo(commit.authored_date)
    })
  }

  // Read i18n strings from the parent mainTree container (data-file-tree-i18n-* attributes)
  _i18n(key) {
    const container = this.element.closest("[data-file-tree-i18n-just-now]")
    return container?.dataset[`fileTreeI18n${key.charAt(0).toUpperCase()}${key.slice(1)}`] || ""
  }

  _interpolate(template, count) {
    // Rails i18n pluralization produces "one" / "other" variants separated at " | "
    // but we pass a single template with __count__ placeholder
    return template.replace("__count__", count)
  }

  timeAgo(dateStr) {
    if (!dateStr) return ""
    const diff = (Date.now() - new Date(dateStr)) / 1000
    if (diff < 60)          return this._i18n("justNow") || "just now"
    if (diff < 3600)        return this._interpolate(this._i18n("minutesAgo"), Math.floor(diff / 60))
    if (diff < 86400)       return this._interpolate(this._i18n("hoursAgo"),   Math.floor(diff / 3600))
    if (diff < 86400 * 30)  return this._interpolate(this._i18n("daysAgo"),    Math.floor(diff / 86400))
    if (diff < 86400 * 365) return this._interpolate(this._i18n("monthsAgo"),  Math.floor(diff / 86400 / 30))
    return this._interpolate(this._i18n("yearsAgo"), Math.floor(diff / 86400 / 365))
  }
}
