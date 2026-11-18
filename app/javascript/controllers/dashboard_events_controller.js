import { Controller } from "@hotwired/stimulus"
import flatpickr from "flatpickr"

export default class extends Controller {
  static targets = ["list", "loadMoreContainer", "loadMoreBtn"]
  static values  = { i18n: Object, prevId: Number, hasMore: Boolean }

  connect() {
    this.i18n = JSON.parse(this.element.dataset.dashboardEventsI18nValue || "{}")
  }

  loadMore() {
    if (!this.prevIdValue) return

    const btn = this.loadMoreBtnTarget
    btn.disabled = true

    fetch(`/dashboard/events?prev_id=${this.prevIdValue}&per_page=15`, {
      headers: { "Accept": "application/json", "X-Requested-With": "XMLHttpRequest" }
    })
      .then(r => r.json())
      .then(({ items, has_more, prev_id }) => {
        if (items.length) {
          this._appendEvents(items)
          this.prevIdValue = prev_id || 0
        }
        if (!has_more) {
          this.loadMoreContainerTarget.remove()
        } else {
          btn.disabled = false
        }
      })
      .catch(() => { btn.disabled = false })
  }

  _appendEvents(items) {
    const byDate = {}
    items.forEach(e => {
      const day = (e.created_at || "").slice(0, 10)
      if (!byDate[day]) byDate[day] = []
      byDate[day].push(e)
    })

    Object.entries(byDate).forEach(([ date, events ]) => {
      const calIcon = `<i class="ri-calendar-line text-gray-400"></i>`
      const dateHeader = `<div class="flex items-center gap-2 mb-4 mt-2">${calIcon}<span class="text-sm font-semibold text-gray-600">${this.esc(this.formatDate(date))}</span></div>`
      this.loadMoreContainerTarget.insertAdjacentHTML("beforebegin", dateHeader)

      // group consecutive events by author
      const authorGroups = []
      events.forEach(ev => {
        const aid = ev.author?.id
        if (authorGroups.length && authorGroups[authorGroups.length - 1][0].author?.id === aid) {
          authorGroups[authorGroups.length - 1].push(ev)
        } else {
          authorGroups.push([ev])
        }
      })

      authorGroups.forEach(group => {
        const html = this._renderAuthorGroup(group)
        this.loadMoreContainerTarget.insertAdjacentHTML("beforebegin", html)
      })
    })
  }

  _renderAuthorGroup(events) {
    const first  = events[0]
    const author = first.author || {}
    const avatar = author.avatar_url
      ? `<img src="${this.esc(author.avatar_url)}" class="w-8 h-8 rounded-full flex-shrink-0 object-cover">`
      : `<span class="w-8 h-8 rounded-full bg-gray-200 flex items-center justify-center text-xs font-bold text-gray-500 flex-shrink-0">${this.esc((author.name || "?")[0].toUpperCase())}</span>`

    const authorLink = `<a href="/profile/${this.esc(author.username || '')}" target="_blank" class="font-semibold text-gray-800 hover:text-(--color-primary) text-sm">${this.esc(author.name || author.username || '')}</a>`

    const items = events.map(ev => `
      <div class="flex items-start gap-1.5 text-sm text-gray-600 py-0.5">
        <span>${this.esc(ev.action_label || ev.action || '')}</span>
        ${ev.target_link ? `<a href="${this.esc(ev.target_link)}" class="text-(--color-primary) hover:underline truncate">${this.esc(ev.target_title || '')}</a>` : ''}
      </div>`).join('')

    return `
      <div class="flex gap-3 mb-4">
        ${avatar}
        <div class="flex-1 min-w-0">
          <div class="flex items-center gap-1.5 mb-1">${authorLink}</div>
          ${items}
        </div>
      </div>`
  }

  // Render an ISO day key with the locale's flatpickr tokens (i18n.date_format,
  // fed from date.formats.flatpickr by the server). Parse as a local calendar
  // date — new Date("YYYY-MM-DD") would shift a day in negative UTC offsets.
  formatDate(iso) {
    if (!iso) return ""
    const [y, m, d] = iso.split("-").map(Number)
    return flatpickr.formatDate(new Date(y, m - 1, d), this.i18n.date_format || "Y-m-d")
  }

  esc(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;").replace(/'/g, "&#39;")
  }
}
