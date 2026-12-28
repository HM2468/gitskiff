import { Controller } from "@hotwired/stimulus"
import { diagramTheme, renderDiagram, prepareSource, MAX_DIAGRAMS } from "lib/mermaid_renderer"
import { attachDiagramViewport } from "lib/diagram_viewport"

const SELECTOR = ".prose pre.markdown-mermaid-source"

export default class extends Controller {
  static values = { labels: Object }

  connect() {
    this.stopped = false
    this.records = new Map()
    this.intersection = new IntersectionObserver((entries) => {
      for (const entry of entries) if (entry.isIntersecting) this.render(entry.target)
    })
    this.resize = new ResizeObserver((entries) => {
      for (const entry of entries) if (entry.contentRect.width > 0) this.render(entry.target)
    })
    this.observer = new MutationObserver((mutations) => {
      for (const pre of this.records.keys()) if (!this.element.contains(pre)) this.restore(pre)
      for (const mutation of mutations) {
        for (const node of mutation.addedNodes) if (node.nodeType === Node.ELEMENT_NODE) this.discover(node)
        const target = mutation.target.nodeType === Node.ELEMENT_NODE ? mutation.target : mutation.target.parentElement
        const source = target?.closest("pre.markdown-mermaid-source")
        if (source && this.records.has(source) && this.records.get(source).source !== source.textContent) {
          this.restore(source)
          this.discover(source)
        }
      }
    })
    this.observer.observe(this.element, { childList: true, characterData: true, subtree: true })
    let theme = diagramTheme()
    this.themeObserver = new MutationObserver(() => {
      const nextTheme = diagramTheme()
      if (theme === nextTheme) return
      theme = nextTheme
      if (this.stopped) return
      for (const [pre, record] of this.records) {
        if (record.state === "complete" || record.state === "rendering") this.restore(pre)
      }
      this.discover(this.element)
    })
    this.themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] })
    this.beforeCache = () => this.stop()
    this.resume = () => {
      if (!this.stopped) return
      this.stopped = false
      this.observer.observe(this.element, { childList: true, characterData: true, subtree: true })
      this.discover(this.element)
    }
    document.addEventListener("turbo:before-cache", this.beforeCache)
    document.addEventListener("turbo:load", this.resume)
    this.discover(this.element)
  }

  discover(node) {
    if (this.stopped || node.closest(".markdown-diagram")) return
    const blocks = [...node.querySelectorAll(SELECTOR)]
    if (node.matches(SELECTOR)) blocks.unshift(node)
    for (const pre of blocks) {
      if (this.records.has(pre) || pre.closest(".markdown-diagram")) continue
      const record = { source: pre.textContent, state: "waiting" }
      this.records.set(pre, record)
      try {
        prepareSource(record.source)
        if (this.records.size > MAX_DIAGRAMS) throw { reason: "limit" }
        this.intersection.observe(pre)
        this.resize.observe(pre)
      } catch (error) {
        this.failure(pre, record, error.reason || "invalid")
      }
    }
  }

  async render(pre) {
    const record = this.records.get(pre)
    if (
      !record ||
      record.state !== "waiting" ||
      !pre.getClientRects().length ||
      pre.getBoundingClientRect().width === 0
    )
      return
    record.state = "rendering"
    this.intersection.unobserve(pre)
    this.resize.unobserve(pre)
    const current = () =>
      !this.stopped &&
      this.records.get(pre) === record &&
      this.element.contains(pre) &&
      record.source === pre.textContent
    try {
      const svg = await renderDiagram(record.source, current)
      if (!svg || !current()) return
      const figure = document.createElement("figure")
      figure.className = "markdown-diagram"
      const viewport = document.createElement("div")
      viewport.className = "markdown-diagram-viewport"
      viewport.tabIndex = 0
      viewport.setAttribute("aria-label", this.labelsValue.diagram)
      svg.setAttribute("aria-label", this.labelsValue.diagram)
      viewport.append(svg)
      const details = document.createElement("details")
      const summary = document.createElement("summary")
      summary.textContent = this.labelsValue.source
      details.append(summary)
      pre.before(figure)
      details.append(pre)
      figure.append(viewport, details)
      record.wrapper = figure
      record.navigation = attachDiagramViewport(viewport, svg, this.labelsValue)
      record.state = "complete"
    } catch (error) {
      if (current()) this.failure(pre, record, error.reason || "invalid")
    }
  }

  failure(pre, record, reason) {
    record.state = "failed"
    const message = document.createElement("p")
    message.className = "markdown-diagram-error"
    message.setAttribute("role", "status")
    message.textContent = this.labelsValue[reason] || this.labelsValue.invalid
    pre.after(message)
    record.message = message
  }

  restore(pre) {
    const record = this.records.get(pre)
    if (!record) return
    this.intersection.unobserve(pre)
    this.resize.unobserve(pre)
    record.navigation?.destroy()
    if (record.wrapper?.contains(pre)) record.wrapper.replaceWith(pre)
    else record.wrapper?.remove()
    record.message?.remove()
    this.records.delete(pre)
  }

  stop() {
    this.stopped = true
    this.observer.disconnect()
    this.intersection.disconnect()
    this.resize.disconnect()
    for (const pre of this.records.keys()) this.restore(pre)
  }

  disconnect() {
    this.stop()
    this.themeObserver.disconnect()
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    document.removeEventListener("turbo:load", this.resume)
  }
}
