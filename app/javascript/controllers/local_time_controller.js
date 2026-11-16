import { Controller } from "@hotwired/stimulus"
import { formatTime, formatRelative, formatTooltip } from "lib/time_format"

// Shows a <time datetime="…Z"> from local_time_tag in the browser's time zone.
// The server renders a labeled UTC fallback; this replaces it on connect.
// Relative times ("5 minutes ago") refresh every minute while connected.
export default class extends Controller {
  static values = { format: { type: String, default: "short" } }

  connect() {
    this.date = new Date(this.element.getAttribute("datetime"))
    if (Number.isNaN(this.date.getTime())) return

    this.render()
    this.element.title = formatTooltip(this.date)
    if (this.formatValue === "relative") this.timer = setInterval(() => this.render(), 60_000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  render() {
    this.element.textContent = this.formatValue === "relative"
      ? formatRelative(this.date)
      : formatTime(this.date, this.formatValue)
  }
}
