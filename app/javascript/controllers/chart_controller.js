import { Controller } from "@hotwired/stimulus"
import Chart from "chart.js/auto"

// Renders a Chart.js chart from a server-built config ({ type, data, options }).
// Shared look (font, grid, legend, tooltip) is applied here so views only
// describe the data.
export default class extends Controller {
  static values = { config: Object }

  connect() {
    const { type, data, options = {}, tooltipTitles } = this.configValue
    const canvas = document.createElement("canvas")
    this.element.replaceChildren(canvas)
    const chartOptions = this.mergeOptions(type, options)
    if (tooltipTitles) {
      chartOptions.plugins.tooltip.callbacks = {
        title: ([item]) => (item ? tooltipTitles[item.dataIndex] : ""),
      }
    }
    this.chart = new Chart(canvas, { type, data, options: chartOptions })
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
      ticks: { color: "#9ca3af", padding: 6, precision: 0 },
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
          labels: { color: "#4b5563", boxWidth: 8, boxHeight: 8, usePointStyle: true, padding: 12 },
        },
        tooltip: { backgroundColor: "#111827", padding: 8, cornerRadius: 6, boxPadding: 4 },
      },
      scales: circular ? {} : { x: { ...axis, grid: { display: false } }, y: { ...axis, beginAtZero: true } },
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
