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
    const gap = 8
    let left = gap
    let right = window.innerWidth - gap
    let top = 0
    for (let parent = this.element.parentElement; parent; parent = parent.parentElement) {
      const { overflowX, overflowY } = getComputedStyle(parent)
      if (overflowX === "visible" && overflowY === "visible") continue
      const bounds = parent.getBoundingClientRect()
      if (overflowX !== "visible") {
        left = Math.max(left, bounds.left + gap)
        right = Math.min(right, bounds.right - gap)
      }
      if (overflowY !== "visible") top = Math.max(top, bounds.top)
    }
    tooltip.style.maxWidth = `min(32rem, ${right - left}px)`
    const width = tooltip.offsetWidth
    const center = anchor.left + anchor.width / 2
    const position = Math.max(left, Math.min(center - width / 2, right - width))
    tooltip.style.setProperty("--document-title-tooltip-left", `${position - anchor.left}px`)
    tooltip.classList.toggle("tooltip-tip--below",
      anchor.top - tooltip.offsetHeight - gap < top)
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
