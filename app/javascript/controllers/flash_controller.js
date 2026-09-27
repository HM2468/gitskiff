import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { duration: { type: Number, default: 4000 } }

  connect() {
    this.element.style.transform = "translateY(-1rem)"
    this.element.style.opacity = "0"
    this.element.style.transition = "transform 0.3s ease, opacity 0.3s ease"

    requestAnimationFrame(() => {
      requestAnimationFrame(() => {
        this.element.style.transform = "translateY(0)"
        this.element.style.opacity = "1"
      })
    })

    if (this.durationValue > 0) {
      this._timer = setTimeout(() => this.dismiss(), this.durationValue)
    }
  }

  disconnect() {
    clearTimeout(this._timer)
  }

  // Leaves time for feedback shown inside the element (e.g. a "Copied" tip)
  dismissLater() {
    clearTimeout(this._timer)
    this._timer = setTimeout(() => this.dismiss(), 1500)
  }

  dismiss() {
    this.element.style.transform = "translateY(-1rem)"
    this.element.style.opacity = "0"
    setTimeout(() => this.element.remove(), 300)
  }
}
