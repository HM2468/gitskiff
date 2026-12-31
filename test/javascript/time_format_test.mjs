import { test } from "node:test"
import assert from "node:assert/strict"

// The locale config layouts/_local_time_config renders (subset of en / zh-CN).
const CONFIG = {
  en: {
    locale: "en",
    time_formats: { default: "%b %-d, %Y %H:%M", short: "%b %-d, %H:%M", with_seconds: "%b %-d, %Y %H:%M:%S" },
    date_formats: { default: "%b %-d, %Y", long: "%B %-d, %Y", short: "%b %-d" },
    relative: {
      just_now: { other: "just now" },
      minutes_ago: { one: "%{count} minute ago", other: "%{count} minutes ago" },
      hours_ago: { one: "%{count} hour ago", other: "%{count} hours ago" },
      days_ago: { one: "%{count} day ago", other: "%{count} days ago" },
      months_ago: { one: "%{count} month ago", other: "%{count} months ago" },
      years_ago: { one: "%{count} year ago", other: "%{count} years ago" },
    },
  },
  "zh-CN": {
    locale: "zh-CN",
    time_formats: { default: "%Y-%m-%d %H:%M", short: "%-m月%-d日 %H:%M", with_seconds: "%Y-%m-%d %H:%M:%S" },
    date_formats: { default: "%Y-%m-%d", long: "%Y年%-m月%-d日", short: "%-m月%-d日" },
    relative: { just_now: { other: "刚刚" }, minutes_ago: { other: "%{count} 分钟前" } },
  },
}

// The module caches its config, so each locale gets a fresh import.
async function load(locale) {
  globalThis.document = {
    getElementById: () => ({ textContent: JSON.stringify(CONFIG[locale]) }),
    documentElement: { lang: locale },
  }
  return import(`../../app/javascript/lib/time_format.js?${locale}`)
}

const INSTANT = new Date("2026-11-16T07:35:51Z")

test("formats an instant in the browser zone with the Rails locale patterns", async () => {
  const en = await load("en")
  const cases = { "Asia/Shanghai": "Nov 16, 15:35", "America/New_York": "Nov 16, 02:35", UTC: "Nov 16, 07:35" }
  for (const [zone, expected] of Object.entries(cases)) {
    process.env.TZ = zone
    assert.equal(en.formatTime(INSTANT, "short"), expected, zone)
  }

  process.env.TZ = "Asia/Shanghai"
  assert.equal(en.formatTime(INSTANT, "default"), "Nov 16, 2026 15:35")
  assert.equal(en.formatTime(INSTANT, "with_seconds"), "Nov 16, 2026 15:35:51")
  assert.equal(en.formatTime(INSTANT, "date_long"), "November 16, 2026")
})

test("the local day of an instant follows the zone across midnight", async () => {
  const zh = await load("zh-CN")
  const lateUtc = new Date("2026-11-16T23:30:00Z")
  process.env.TZ = "Asia/Shanghai"
  assert.equal(zh.formatTime(lateUtc, "date"), "2026-11-17")
  assert.equal(zh.formatTime(lateUtc, "short"), "11月17日 07:30")
  process.env.TZ = "America/New_York"
  assert.equal(zh.formatTime(lateUtc, "date"), "2026-11-16")
})

test("relative times mirror time_ago_label, with plural forms", async () => {
  const en = await load("en")
  const now = new Date("2026-11-16T12:00:00Z")
  const ago = (seconds) => new Date(now - seconds * 1000)
  assert.equal(en.formatRelative(ago(30), now), "just now")
  assert.equal(en.formatRelative(ago(-30), now), "just now", "future instants are not negative")
  assert.equal(en.formatRelative(ago(61), now), "1 minute ago")
  assert.equal(en.formatRelative(ago(5 * 60), now), "5 minutes ago")
  assert.equal(en.formatRelative(ago(2 * 86400), now), "2 days ago")
  assert.equal(en.formatRelative(ago(400 * 86400), now), "1 year ago")
})
