import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["text", "ellipsis", "tooltip"]
  static values = { full: String }

  connect() {
    this.observer = new ResizeObserver(() => this.fit())
    this.observer.observe(this.element)
    this.fit()
  }

  disconnect() {
    this.observer.disconnect()
  }

  positionTooltip() {
    const tooltip = this.tooltipTarget
    const anchor = this.ellipsisTarget.getBoundingClientRect()
    const pane = this.element.closest("#kb_content")?.parentElement.getBoundingClientRect()
    const gap = 8
    const left = Math.max(0, pane?.left ?? 0) + gap
    const right = Math.min(window.innerWidth, pane?.right ?? window.innerWidth) - gap
    tooltip.style.maxWidth = `min(32rem, ${right - left}px)`
    const width = tooltip.offsetWidth
    const center = anchor.left + anchor.width / 2
    const position = Math.max(left, Math.min(center - width / 2, right - width))
    tooltip.style.setProperty("--kb-title-tooltip-left", `${position - anchor.left}px`)
    tooltip.classList.toggle("tooltip-tip--below",
      anchor.top - tooltip.offsetHeight - gap < Math.max(0, pane?.top ?? 0))
  }

  fit() {
    if (!this.element.clientWidth) return
    const lineHeight = parseFloat(getComputedStyle(this.element).lineHeight)
    // The inline edit button can make its line box slightly taller than the text.
    const fits = () => this.element.getBoundingClientRect().height < lineHeight * 2.5
    this.textTarget.textContent = this.fullValue
    this.ellipsisTarget.hidden = true
    if (fits()) return

    const characters = Array.from(this.fullValue)
    this.ellipsisTarget.hidden = false
    let first = 0
    let last = characters.length
    while (first < last) {
      const middle = Math.ceil((first + last) / 2)
      this.textTarget.textContent = characters.slice(0, middle).join("").trimEnd()
      if (fits()) first = middle
      else last = middle - 1
    }
    this.textTarget.textContent = characters.slice(0, first).join("").trimEnd()
  }
}
