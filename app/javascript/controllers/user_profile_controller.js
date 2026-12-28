import { Controller } from "@hotwired/stimulus"
import flatpickr from "flatpickr"

export default class extends Controller {
  static targets = ["heatmap", "events", "loadMore", "yearDropdown"]
  static values = { username: String }

  connect() {
    this.i18n = JSON.parse(this.element.dataset.userProfileI18nValue || "{}")
    this.prevId = null
    this.year = new Date().getFullYear()
    this.element["userProfile"] = this

    this.timezone = Intl.DateTimeFormat().resolvedOptions().timeZone
    if (this.hasHeatmapTarget) this.loadYears()
    this.loadEvents()
  }

  //  Year selector

  loadYears() {
    const url = this.contributionYearsUrl()
    fetch(url, { headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest" } })
      .then((r) => r.json())
      .then(({ years }) => {
        this._renderYearMenu(years)
        this.loadHeatmap()
      })
      .catch(() => this.loadHeatmap())
  }

  _renderYearMenu(years) {
    const wrapper = this.yearDropdownTarget
    const menu = wrapper.querySelector("[data-dropdown-target='menu']")
    const label = wrapper.querySelector("[data-dropdown-target='triggerLabel']")
    if (!menu) return

    menu.innerHTML = years
      .map(
        (y) => `
      <button data-year="${y}"
              class="dropdown-item px-4${y === this.year ? " selected" : ""}">
        ${y}
      </button>`
      )
      .join("")

    menu.querySelectorAll("button[data-year]").forEach((btn) => {
      btn.addEventListener("click", () => {
        this.selectYear(parseInt(btn.dataset.year))
        menu.querySelectorAll("button[data-year]").forEach((b) => {
          b.classList.toggle("selected", b === btn)
        })
        if (label) label.textContent = btn.dataset.year
        menu.classList.add("hidden")
      })
    })
  }

  selectYear(year) {
    this.year = year
    this.selectedDate = null
    this.loadEvents()
    this.loadHeatmap()
  }

  //  Contribution heatmap

  loadHeatmap() {
    const url = this.contributionCalendarUrl(`year=${this.year}`)
    fetch(url, { headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest" } })
      .then((r) => r.json())
      .then((calendar) => this.renderHeatmap(calendar))
      .catch(() => {
        this.heatmapTarget.innerHTML = `<span class="text-red-400">${this.esc(this.i18n.load_failed ?? "")}</span>`
      })
  }

  renderHeatmap({ from, to, timezone, contributions }) {
    this.timezone = timezone
    if (!from || !to) {
      this.heatmapTarget.innerHTML = `<p class="text-gray-400 text-sm">${this.esc(this.i18n.no_contributions ?? "")}</p>`
      return
    }
    this.year = Number(to.slice(0, 4))

    // Use calendar dates supplied by the backend, independent of browser DST.
    const endDate = new Date(`${to}T00:00:00Z`)
    const rangeStart = new Date(`${from}T00:00:00Z`)
    const startDate = new Date(rangeStart)

    // Align startDate to Sunday
    const startDay = startDate.getUTCDay() // 0=Sun
    startDate.setUTCDate(startDate.getUTCDate() - startDay)

    const weeks = []
    const current = new Date(startDate)
    let week = []
    while (current <= endDate) {
      if (current.getUTCDay() === 0 && week.length) {
        weeks.push(week)
        week = []
      }
      const key = this.dateKey(current)
      const count = contributions[key] ?? 0
      week.push({ date: key, count, inRange: current >= rangeStart })
      current.setUTCDate(current.getUTCDate() + 1)
    }
    if (week.length) weeks.push(week)

    // Stats
    const counts = Object.values(contributions).map(Number)
    const maxDay = Math.max(...counts, 1)

    // Month labels: first week where month changes
    // ISO calendar date: YYYY-MM-DD
    // Abbreviated month names come from the locale (date.abbr_month_names,
    // a 13-slot array with null first); fall back to English.
    const monthNames =
      (this.i18n.months || []).length === 13
        ? this.i18n.months.slice(1)
        : ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    const monthLabels = weeks.map((wk, wi) => {
      const first = wk.find((d) => d.date)
      if (!first) return ""
      const m = parseInt(first.date.slice(5, 7)) - 1
      if (wi === 0) return monthNames[m]
      const prev = weeks[wi - 1].find((d) => d.date)
      const pm = prev ? parseInt(prev.date.slice(5, 7)) - 1 : -1
      return m !== pm ? monthNames[m] : ""
    })

    const CELL = 12,
      GAP = 2
    const weekCount = weeks.length
    const svgW = weekCount * (CELL + GAP)
    const svgH = 7 * (CELL + GAP) + 20 // 20px for month labels

    const cells = weeks
      .map((wk, wi) => {
        return wk
          .map((day, di) => {
            if (!day.inRange) return ""
            const color = this.levelColor(day.count, maxDay)
            const x = wi * (CELL + GAP)
            const y = di * (CELL + GAP) + 20
            const label = this.contributionTip(day.date, day.count)
            return `<rect x="${x}" y="${y}" width="${CELL}" height="${CELL}" rx="2" fill="${color}" data-tip="${label}" data-date="${day.date}" tabindex="0" role="button" aria-label="${label}" style="cursor:pointer;"></rect>`
          })
          .join("")
      })
      .join("")

    const labels = weeks
      .map((_, wi) => {
        if (!monthLabels[wi]) return ""
        const x = wi * (CELL + GAP)
        return `<text x="${x}" y="13" class="text-2xs" style="fill:#6b7280;">${monthLabels[wi]}</text>`
      })
      .join("")

    const DOW = ["", "Mon", "", "Wed", "", "Fri", ""]
    const dowLabels = DOW.map((label, i) => {
      if (!label) return ""
      const y = i * (CELL + GAP) + 20 + CELL / 2 + 3
      return `<text x="-22" y="${y}" class="text-2xs" style="fill:#9ca3af;">${label}</text>`
    }).join("")

    const totalW = svgW + 28
    this.heatmapTarget.style.position = "relative"
    this.heatmapTarget.innerHTML = `
      <div id="heatmap-tip" class="text-xs" style="display:none;position:fixed;z-index:100;background:#1f2937;color:#fff;padding:4px 8px;border-radius:4px;pointer-events:none;white-space:nowrap;"></div>
      <svg viewBox="0 0 ${totalW} ${svgH}" width="100%" style="display:block;overflow:visible">
        <g transform="translate(26,0)">
          ${labels}
          ${cells}
          ${dowLabels}
        </g>
      </svg>`

    const tip = this.heatmapTarget.querySelector("#heatmap-tip")
    const svg = this.heatmapTarget.querySelector("svg")
    svg.addEventListener("mousemove", (e) => {
      // e.target is the exact SVG element under the cursor
      const cell = e.target.dataset?.tip ? e.target : e.target.closest?.("rect[data-tip]")
      if (!cell) {
        tip.style.display = "none"
        return
      }
      tip.textContent = cell.dataset.tip
      tip.style.display = "block"
      tip.style.left = e.clientX + 12 + "px"
      tip.style.top = e.clientY - 28 + "px"
    })
    svg.addEventListener("mouseleave", () => {
      tip.style.display = "none"
    })
    const select = (e) => {
      const cell = e.target.closest?.("rect[data-date]")
      if (!cell) return
      this.selectedDate = this.selectedDate === cell.dataset.date ? null : cell.dataset.date
      this.loadEvents()
    }
    svg.addEventListener("click", select)
    svg.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault()
        select(e)
      }
    })
  }

  levelColor(count, max) {
    if (count === 0) return "var(--app-contribution-empty-bg)"
    const ratio = count / max
    if (ratio <= 0.25) return "#c6e48b"
    if (ratio <= 0.5) return "#7bc96f"
    if (ratio <= 0.75) return "#239a3b"
    return "#196127"
  }

  // Heatmap cell tooltip: "%{date}: %{count} contributions" with the date
  // rendered through the locale's flatpickr tokens (i18n.date_format).
  contributionTip(isoDate, count) {
    const template = this.i18n.contribution_tip || "%{date}: %{count} contributions"
    return template.replace("%{date}", this.formatDay(isoDate)).replace("%{count}", count)
  }

  // Parse as a local calendar date — new Date("YYYY-MM-DD") would shift a
  // day in negative UTC offsets.
  formatDay(isoDate) {
    if (!isoDate) return ""
    const [y, m, d] = isoDate.split("-").map(Number)
    return flatpickr.formatDate(new Date(y, m - 1, d), this.i18n.date_format || "Y-m-d")
  }

  // ISO date in UTC for date-only arithmetic
  dateKey(d) {
    const dd = String(d.getUTCDate()).padStart(2, "0")
    const m = String(d.getUTCMonth() + 1).padStart(2, "0")
    const y = d.getUTCFullYear()
    return `${y}-${m}-${dd}`
  }

  streaks(contributions, endDate) {
    const end = new Date(endDate)
    let longest = 0,
      current = 0,
      running = 0
    const d = new Date(end)
    let inCur = true

    for (let i = 0; i < 366; i++) {
      const key = this.dateKey(d)
      const count = contributions[key] ?? 0
      if (count > 0) {
        running++
        longest = Math.max(longest, running)
        if (inCur) current++
      } else {
        running = 0
        inCur = false
      }
      d.setUTCDate(d.getUTCDate() - 1)
    }
    return { longest, current }
  }

  //  Activity events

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
    const params = new URLSearchParams(query || "")
    if (this.timezone) params.set("timezone", this.timezone)
    if (this.selectedDate) params.set("date", this.selectedDate)
    return `${path}?${params}`
  }

  contributionYearsUrl() {
    return `/profile/${this.usernameValue}/contribution_years?timezone=${encodeURIComponent(this.timezone)}`
  }

  contributionCalendarUrl(query = null) {
    const path = `/profile/${this.usernameValue}/contribution_calendar`
    const params = new URLSearchParams(query || "")
    if (this.timezone) params.set("timezone", this.timezone)
    if (this.selectedDate) params.set("date", this.selectedDate)
    return `${path}?${params}`
  }

  fetchEvents(url, replace) {
    fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      .then((r) => {
        this.prevId = r.headers.get("X-Events-Prev-Id") || null
        const noMore = r.headers.get("X-Events-Has-More") !== "true"
        this.loadMoreTarget.classList.toggle("hidden", noMore)
        return r.text()
      })
      .then((html) => {
        if (replace) {
          this.eventsTarget.innerHTML = html
        } else {
          this.loadMoreTarget.insertAdjacentHTML("beforebegin", html)
        }
      })
      .catch(() => {
        if (replace)
          this.eventsTarget.innerHTML = `<p class="text-red-400 text-sm text-center py-8">${this.esc(this.i18n.activity_load_failed ?? "")}</p>`
      })
  }

  esc(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;")
  }
}
