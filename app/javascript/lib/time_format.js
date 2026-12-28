// Formats UTC instants in the browser's time zone, using the strftime patterns
// and relative-time strings of the Rails locale (rendered once per page by
// layouts/_local_time_config into #local-time-config), so pages keep the
// exact formats of l(time) while the zone follows the viewer's system.

let config = null

function loadConfig() {
  if (config) return config
  const node = document.getElementById("local-time-config")
  config = node ? JSON.parse(node.textContent) : {}
  config.locale ||= document.documentElement.lang || "en"
  return config
}

// Local calendar fields of an instant in the browser zone (digits only, so
// the locale does not matter here). A formatter pins the zone it was built
// in, so it is cached per current zone (the system zone can change).
const fieldFormatters = new Map()

function fieldFormatter() {
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
  if (!fieldFormatters.has(zone)) {
    fieldFormatters.set(
      zone,
      new Intl.DateTimeFormat("en-US", {
        timeZone: zone,
        year: "numeric",
        month: "2-digit",
        day: "2-digit",
        hour: "2-digit",
        minute: "2-digit",
        second: "2-digit",
        hourCycle: "h23",
      })
    )
  }
  return fieldFormatters.get(zone)
}

function localFields(date) {
  const parts = Object.fromEntries(
    fieldFormatter()
      .formatToParts(date)
      .map((p) => [p.type, p.value])
  )
  return { Y: parts.year, m: parts.month, d: parts.day, H: parts.hour, M: parts.minute, S: parts.second }
}

const monthName = (date, locale, style) => new Intl.DateTimeFormat(locale, { month: style }).format(date)

// Supports the tokens the locale files use: %Y %m %-m %d %-d %H %M %S %b %B.
export function strftime(date, pattern) {
  const { locale } = loadConfig()
  const f = localFields(date)
  return pattern.replace(/%(-?)([YmdHMSbB%])/g, (match, strip, token) => {
    switch (token) {
      case "%":
        return "%"
      case "b":
        return monthName(date, locale, "short")
      case "B":
        return monthName(date, locale, "long")
      default: {
        const value = f[token]
        if (value === undefined) return match
        return strip ? String(Number(value)) : value
      }
    }
  })
}

// format: a time format (default / short / with_seconds) or a date format
// prefixed with "date" (date / date_long / date_short) — the local day of the
// instant.
export function formatTime(date, format = "short") {
  const { time_formats = {}, date_formats = {} } = loadConfig()
  const pattern = format.startsWith("date")
    ? date_formats[format === "date" ? "default" : format.replace(/^date_/, "")]
    : time_formats[format]
  return strftime(date, pattern || time_formats.default || "%Y-%m-%d %H:%M")
}

// Mirrors ApplicationHelper#time_ago_label (thresholds and strings).
export function formatRelative(date, now = new Date()) {
  const { locale, relative = {} } = loadConfig()
  const diff = Math.max(0, (now - date) / 1000)
  const plural = new Intl.PluralRules(locale)
  const say = (key, count) => {
    const forms = relative[key] || {}
    const text = forms[plural.select(count)] || forms.other || ""
    return text.replace("%{count}", count)
  }

  if (diff < 60) return say("just_now", 0)
  if (diff < 3600) return say("minutes_ago", Math.floor(diff / 60))
  if (diff < 86400) return say("hours_ago", Math.floor(diff / 3600))
  if (diff < 86400 * 30) return say("days_ago", Math.floor(diff / 86400))
  if (diff < 86400 * 365) return say("months_ago", Math.floor(diff / 86400 / 30))
  return say("years_ago", Math.floor(diff / 86400 / 365))
}

// Full local timestamp with the zone name, for tooltips.
export function formatTooltip(date) {
  const { locale } = loadConfig()
  return new Intl.DateTimeFormat(locale, {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
    timeZoneName: "short",
  }).format(date)
}

// Tells the server the viewer's zone (the `tz` cookie, read by LocalDay) for
// day-boundary logic: "today", "this week", per-day groupings. Rewritten only
// when the system zone changes.
export function syncTimeZoneCookie() {
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
  if (!zone) return
  const current = document.cookie
    .split("; ")
    .find((c) => c.startsWith("tz="))
    ?.slice(3)
  if (current && decodeURIComponent(current) === zone) return
  document.cookie = `tz=${encodeURIComponent(zone)}; path=/; max-age=31536000; SameSite=Lax`
}
