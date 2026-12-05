import { Controller } from '@hotwired/stimulus'

// Keeps a long-text tooltip card (`tooltip-wrap` + `.tooltip-card`) closed
// unless the clipped text target actually overflows — vertically (a line
// clamp) or horizontally (an ellipsis): toggles `tooltip-suppressed` from a
// ResizeObserver measurement, so text that fits never opens the card and
// reflow re-checks on the fly.
//
// The `more` value covers text the measurement cannot see: a target that
// shows one part of the content while the card holds the rest (a commit
// row's subject line against the card's subject and body). With
// `data-truncated-tooltip-more-value="true"` the card opens although the
// target does not overflow.
//
// With a `card` target the card is also placed on every check: it flips
// above the text (`tooltip-card--above`) when there is no room below inside
// the nearest clipping ancestor (`overflow: hidden` / `auto` / `scroll` pane),
// where it would be cut off.
//
// Markup: `data-controller="truncated-tooltip"` on the `.tooltip-wrap`
// element, `data-truncated-tooltip-target="text"` on the clipped element,
// `data-truncated-tooltip-target="card"` (optional) on the `.tooltip-card`.
// The card may instead sit in a nested `.tooltip-wrap` inside the controller
// element — a small hover zone rather than the whole text; suppression then
// lands on that nested wrap.
export default class extends Controller {
  static targets = ['text', 'card']
  static values = { more: Boolean }

  connect() {
    this.update = () => this._update()
    this.observer = new ResizeObserver(this.update)
    this.observer.observe(this.textTarget)
    if (this.hasCardTarget) this.observer.observe(this.cardTarget)
    // The card is measured where the pointer finds it: the page may have
    // scrolled since the last resize
    this.element.addEventListener('mouseenter', this.update)
    this.update()
  }

  disconnect() {
    this.observer?.disconnect()
    this.observer = null
    this.element.removeEventListener('mouseenter', this.update)
  }

  _update() {
    const el = this.textTarget
    const clipped = this.moreValue || el.scrollHeight > el.clientHeight || el.scrollWidth > el.clientWidth
    // Suppression goes to the wrap the card opens from: the controller
    // element, or the nested hover zone the card lives in
    const wrap = (this.hasCardTarget && this.cardTarget.closest('.tooltip-wrap')) || this.element
    wrap.classList.toggle('tooltip-suppressed', !clipped)
    if (!clipped || !this.hasCardTarget) return

    const card = this.cardTarget
    const clip = this._clipAncestor()
    if (!clip) return
    // The card sits mt-1.5 (6px) below the wrap when it is not flipped
    const roomBelow = clip.getBoundingClientRect().bottom - this.element.getBoundingClientRect().bottom
    card.classList.toggle('tooltip-card--above', roomBelow < card.offsetHeight + 6)
  }

  _clipAncestor() {
    let node = this.element.parentElement
    while (node) {
      const { overflowY } = getComputedStyle(node)
      if (overflowY === 'hidden' || overflowY === 'auto' || overflowY === 'scroll') return node
      node = node.parentElement
    }
    return null
  }
}
