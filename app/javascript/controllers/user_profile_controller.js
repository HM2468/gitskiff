import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["heatmap", "events", "loadMore", "yearDropdown"]
  static values  = { username: String }

  connect() {
    this.i18n      = JSON.parse(this.element.dataset.userProfileI18nValue || "{}")
    this.prevId    = null
    this.year      = new Date().getFullYear()
    this.element["userProfile"] = this

    this.loadYears()
    this.loadEvents()
  }

  // ── Year selector ──────────────────────────────────────────────────────────

  loadYears() {
    const url = this.contributionYearsUrl()
    fetch(url, { headers: { "Accept": "application/json", "X-Requested-With": "XMLHttpRequest" } })
      .then(r => r.json())
      .then(({ years }) => {
        this._renderYearMenu(years)
        this.loadHeatmap()
      })
      .catch(() => this.loadHeatmap())
  }

  _renderYearMenu(years) {
    const wrapper   = this.yearDropdownTarget
    const menu      = wrapper.querySelector("[data-dropdown-target='menu']")
    const label     = wrapper.querySelector("[data-dropdown-target='triggerLabel']")
    if (!menu) return

    menu.innerHTML = years.map(y => `
      <button data-year="${y}"
              class="flex items-center w-full px-4 py-2 text-sm text-gray-700 hover:bg-gray-50 whitespace-nowrap${y === this.year ? " font-semibold text-blue-600" : ""}">
        ${y}
      </button>`).join("")

    menu.querySelectorAll("button[data-year]").forEach(btn => {
      btn.addEventListener("click", () => {
        this.selectYear(parseInt(btn.dataset.year))
        menu.querySelectorAll("button[data-year]").forEach(b => {
          b.classList.toggle("font-semibold", b === btn)
          b.classList.toggle("text-blue-600",  b === btn)
        })
        if (label) label.textContent = btn.dataset.year
        menu.classList.add("hidden")
      })
    })
  }

  selectYear(year) {
    this.year = year
    this.loadHeatmap()
  }

  // ── Contribution heatmap ───────────────────────────────────────────────────

  loadHeatmap() {
    const url = this.contributionCalendarUrl(`year=${this.year}`)
    fetch(url, { headers: { "Accept": "application/json", "X-Requested-With": "XMLHttpRequest" } })
      .then(r => r.json())
      .then(({ contributions }) => this.renderHeatmap(contributions))
      .catch(() => { this.heatmapTarget.innerHTML = `<span class="text-red-400">Failed to load</span>` })
  }

  renderHeatmap(contributions) {
    if (!contributions || !Object.keys(contributions).length) {
      this.heatmapTarget.innerHTML = `<p class="text-gray-400 text-sm">${this.esc(this.i18n.no_contributions ?? "No contributions")}</p>`
      return
    }

    // Build date array covering exactly one year up to Dec 31 of the selected year
    const isCurrentYear = this.year === new Date().getFullYear()
    const endDate   = isCurrentYear ? new Date() : new Date(this.year, 11, 31)
    const startDate = new Date(endDate)
    startDate.setFullYear(startDate.getFullYear() - 1)
    startDate.setDate(startDate.getDate() + 1)

    // Align startDate to Sunday
    const startDay = startDate.getDay() // 0=Sun
    startDate.setDate(startDate.getDate() - startDay)

    const weeks = []
    let current  = new Date(startDate)
    let week     = []
    while (current <= endDate) {
      if (current.getDay() === 0 && week.length) {
        weeks.push(week)
        week = []
      }
      const key   = this.dateKey(current)
      const count = contributions[key] ?? 0
      week.push({ date: key, count, inRange: current >= new Date(endDate.getFullYear() - 1, endDate.getMonth(), endDate.getDate() + 1) })
      current.setDate(current.getDate() + 1)
    }
    if (week.length) weeks.push(week)

    // Stats
    const counts = Object.values(contributions).map(Number)
    const maxDay = Math.max(...counts, 1)

    // Month labels: first week where month changes
    // Key format: DDMMYYYY (date_consec), month is at index 2-3
    const monthNames = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
    const monthLabels = weeks.map((wk, wi) => {
      const first = wk.find(d => d.date)
      if (!first) return ""
      const m = parseInt(first.date.slice(2, 4)) - 1
      if (wi === 0) return monthNames[m]
      const prev = weeks[wi - 1].find(d => d.date)
      const pm   = prev ? parseInt(prev.date.slice(2, 4)) - 1 : -1
      return m !== pm ? monthNames[m] : ""
    })

    const CELL = 12, GAP = 2
    const weekCount = weeks.length
    const svgW = weekCount * (CELL + GAP)
    const svgH = 7 * (CELL + GAP) + 20 // 20px for month labels

    const cells = weeks.map((wk, wi) => {
      return wk.map((day, di) => {
        if (!day.inRange) return ""
        const color = this.levelColor(day.count, maxDay)
        const x = wi * (CELL + GAP)
        const y = di * (CELL + GAP) + 20
        // Format date key DDMMYYYY → YYYY-MM-DD for display
        const dd = day.date.slice(0, 2), mm = day.date.slice(2, 4), yyyy = day.date.slice(4)
        const label = `${yyyy}-${mm}-${dd}: ${day.count} contributions`
        return `<rect x="${x}" y="${y}" width="${CELL}" height="${CELL}" rx="2" fill="${color}" data-tip="${label}" style="cursor:pointer;"></rect>`
      }).join("")
    }).join("")

    const labels = weeks.map((_, wi) => {
      if (!monthLabels[wi]) return ""
      const x = wi * (CELL + GAP)
      return `<text x="${x}" y="13" style="font-size:10px;fill:#6b7280;">${monthLabels[wi]}</text>`
    }).join("")

    const DOW = ["","Mon","","Wed","","Fri",""]
    const dowLabels = DOW.map((label, i) => {
      if (!label) return ""
      const y = i * (CELL + GAP) + 20 + CELL / 2 + 3
      return `<text x="-22" y="${y}" style="font-size:9px;fill:#9ca3af;">${label}</text>`
    }).join("")

    const totalW = svgW + 28
    this.heatmapTarget.style.position = "relative"
    this.heatmapTarget.innerHTML = `
      <div id="heatmap-tip" style="display:none;position:fixed;z-index:100;background:#1f2937;color:#fff;font-size:11px;padding:4px 8px;border-radius:4px;pointer-events:none;white-space:nowrap;"></div>
      <svg viewBox="0 0 ${totalW} ${svgH}" width="100%" style="display:block;overflow:visible">
        <g transform="translate(26,0)">
          ${labels}
          ${cells}
          ${dowLabels}
        </g>
      </svg>`

    const tip = this.heatmapTarget.querySelector("#heatmap-tip")
    const svg = this.heatmapTarget.querySelector("svg")
    svg.addEventListener("mousemove", e => {
      // e.target is the exact SVG element under the cursor
      const cell = e.target.dataset?.tip ? e.target : e.target.closest?.("rect[data-tip]")
      if (!cell) { tip.style.display = "none"; return }
      tip.textContent = cell.dataset.tip
      tip.style.display = "block"
      tip.style.left = (e.clientX + 12) + "px"
      tip.style.top  = (e.clientY - 28) + "px"
    })
    svg.addEventListener("mouseleave", () => { tip.style.display = "none" })
  }

  levelColor(count, max) {
    if (count === 0) return "#ebedf0"
    const ratio = count / max
    if (ratio <= 0.25) return "#c6e48b"
    if (ratio <= 0.50) return "#7bc96f"
    if (ratio <= 0.75) return "#239a3b"
    return "#196127"
  }

  // Matches Ruby Time::DATE_FORMATS[:date_consec] = '%d%m%Y'
  dateKey(d) {
    const dd = String(d.getDate()).padStart(2, "0")
    const m  = String(d.getMonth() + 1).padStart(2, "0")
    const y  = d.getFullYear()
    return `${dd}${m}${y}`
  }

  streaks(contributions, endDate) {
    const end   = new Date(endDate)
    let longest = 0, current = 0, running = 0
    const d     = new Date(end)
    let inCur   = true

    for (let i = 0; i < 366; i++) {
      const key   = this.dateKey(d)
      const count = contributions[key] ?? 0
      if (count > 0) {
        running++
        longest = Math.max(longest, running)
        if (inCur) current++
      } else {
        running = 0
        inCur   = false
      }
      d.setDate(d.getDate() - 1)
    }
    return { longest, current }
  }

  // ── Activity events ────────────────────────────────────────────────────────

  loadEvents() {
    this.prevId = null
    this.fetchEvents(this.eventsUrl(), true)
  }

  loadMoreEvents() {
    if (!this.prevId) return
    this.fetchEvents(this.eventsUrl(`prev_id=${this.prevId}`), false)
  }

  eventsUrl(query = null) {
    const path = `/profile/${this.usernameValue}/events`
    return query ? `${path}?${query}` : path
  }

  contributionYearsUrl() {
    return `/profile/${this.usernameValue}/contribution_years`
  }

  contributionCalendarUrl(query = null) {
    const path = `/profile/${this.usernameValue}/contribution_calendar`
    return query ? `${path}?${query}` : path
  }

  fetchEvents(url, replace) {
    fetch(url, { headers: { "Accept": "text/html", "X-Requested-With": "XMLHttpRequest" } })
      .then(r => {
        this.prevId  = r.headers.get("X-Events-Prev-Id") || null
        const noMore = r.headers.get("X-Events-Has-More") !== "true"
        this.loadMoreTarget.classList.toggle("hidden", noMore)
        return r.text()
      })
      .then(html => {
        if (replace) {
          this.eventsTarget.innerHTML = html
        } else {
          this.loadMoreTarget.insertAdjacentHTML("beforebegin", html)
        }
      })
      .catch(() => {
        if (replace) this.eventsTarget.innerHTML = `<p class="text-red-400 text-sm text-center py-8">Failed to load activity</p>`
      })
  }

  esc(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;").replace(/'/g, "&#39;")
  }
}
