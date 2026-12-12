import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["bar"]

  connect() {
    this.observer = new ResizeObserver(() => this.align())
    this.observer.observe(this.element)
    this.observer.observe(this.barTarget)
    this.align()
  }

  disconnect() {
    this.observer.disconnect()
  }

  align() {
    const { left, width } = this.element.getBoundingClientRect()
    const bar = this.barTarget
    bar.style.left = `${left}px`
    bar.style.width = `${width}px`
    bar.style.position = "fixed"
    this.element.style.minHeight = `${bar.offsetHeight}px`
  }
}
