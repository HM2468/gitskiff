import { Controller } from '@hotwired/stimulus'

// Keeps the long-text tooltip card (`tooltip-wrap` + `.tooltip-card`) closed
// unless the clamped text target actually overflows: toggles
// `tooltip-suppressed` from a ResizeObserver measurement, so untruncated
// text never opens the card and reflow re-checks on the fly.
//
// Markup: `data-controller="truncated-tooltip"` on the `.tooltip-wrap`
// element, `data-truncated-tooltip-target="text"` on the clamped element.
export default class extends Controller {
  static targets = ['text']

  connect() {
    this.update = () => {
      const el = this.textTarget
      this.element.classList.toggle('tooltip-suppressed', el.scrollHeight <= el.clientHeight)
    }
    this.observer = new ResizeObserver(this.update)
    this.observer.observe(this.textTarget)
    this.update()
  }

  disconnect() {
    this.observer?.disconnect()
    this.observer = null
  }
}
