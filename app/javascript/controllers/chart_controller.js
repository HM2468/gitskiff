import { Controller } from "@hotwired/stimulus"
import Chart from "chart.js/auto"

// Opt-in value labels drawn on pie / doughnut slices:
//   options.plugins.sliceLabels = { display: true, suffix: "%", minRatio: 0.04 }
// Slices smaller than minRatio of the total are skipped (the legend still
// shows them) so labels never overlap.
const sliceLabels = {
  id: "sliceLabels",
  afterDatasetsDraw(chart, _args, opts) {
    if (!opts?.display) return
    const dataset = chart.data.datasets[0]
    if (!dataset) return
    const values = dataset.data.map(Number)
    const total = values.reduce((sum, v, i) => sum + (chart.getDataVisibility(i) ? v : 0), 0)
    const { ctx } = chart
    ctx.save()
    ctx.fillStyle = opts.color || "#fff"
    ctx.font = `600 12px ${Chart.defaults.font.family}`
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    chart.getDatasetMeta(0).data.forEach((arc, i) => {
      if (!total || !chart.getDataVisibility(i) || values[i] / total < (opts.minRatio ?? 0.04)) return
      const { x, y } = arc.tooltipPosition()
      ctx.fillText(`${values[i]}${opts.suffix || ""}`, x, y)
    })
    ctx.restore()
  }
}

// Renders a Chart.js chart from a server-built config ({ type, data, options }).
// Shared look (font, grid, legend, tooltip) is applied here so views only
// describe the data.
export default class extends Controller {
  static values = { config: Object }

  connect() {
    const { type, data, options = {} } = this.configValue
    const canvas = document.createElement("canvas")
    this.element.replaceChildren(canvas)
    this.chart = new Chart(canvas, { type, data, options: this.mergeOptions(type, options), plugins: [ sliceLabels ] })
  }

  disconnect() {
    this.chart?.destroy()
    this.chart = null
  }

  mergeOptions(type, options) {
    const circular = type === "doughnut" || type === "pie"
    const axis = {
      grid: { color: "#f3f4f6", drawTicks: false },
      border: { display: false },
      ticks: { color: "#9ca3af", padding: 6, precision: 0 }
    }
    const base = {
      responsive: true,
      maintainAspectRatio: false,
      animation: { duration: 600 },
      interaction: { mode: circular ? "nearest" : "index", intersect: circular },
      plugins: {
        legend: {
          display: circular || (this.configValue.data.datasets || []).length > 1,
          position: circular ? "right" : "top",
          align: circular ? "center" : "end",
          labels: { color: "#4b5563", boxWidth: 8, boxHeight: 8, usePointStyle: true, padding: 12 }
        },
        tooltip: { backgroundColor: "#111827", padding: 8, cornerRadius: 6, boxPadding: 4 }
      },
      scales: circular ? {} : { x: { ...axis, grid: { display: false } }, y: { ...axis, beginAtZero: true } }
    }
    return this.deepMerge(base, options)
  }

  deepMerge(target, source) {
    Object.entries(source).forEach(([key, value]) => {
      const isObject = value && typeof value === "object" && !Array.isArray(value)
      target[key] = isObject ? this.deepMerge({ ...(target[key] || {}) }, value) : value
    })
    return target
  }
}
