import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String }

  connect() {
    this.messageTemplate = this.element.closest('[data-controller~="repo-sidebar"]')?.querySelector('template[data-commit-message-template]')
    const recent = this.element.querySelector('[data-recent-message]')
    if (recent) this.showMessage(recent, recent.textContent)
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

      if (msgEl) this.showMessage(msgEl, commit.message || commit.title || "")
      if (timeEl) timeEl.textContent = this.timeAgo(commit.authored_date)
    })
  }

  showMessage(cell, message) {
    if (!this.messageTemplate) {
      cell.textContent = message
      return
    }
    const preview = this.messageTemplate.content.cloneNode(true)
    const [title, ...lines] = message.trim().split("\n")
    const body = preview.querySelector('.tooltip-card-body')
    body.textContent = lines.join("\n").trim()
    body.hidden = !body.textContent
    preview.firstElementChild.dataset.truncatedTooltipMoreValue = String(!body.hidden)
    preview.querySelector('.commit-message-ink').textContent = title
    preview.querySelector('.tooltip-card-title').textContent = title
    cell.replaceChildren(preview)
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
