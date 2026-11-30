import { Controller } from '@hotwired/stimulus'

// Keeps a long-text tooltip card (`tooltip-wrap` + `.tooltip-card`) closed
// unless the clipped text target actually overflows — vertically (a line
// clamp) or horizontally (an ellipsis): toggles `tooltip-suppressed` from a
// ResizeObserver measurement, so text that fits never opens the card and
// reflow re-checks on the fly.
//
// With a `card` target the card is also placed on every check: it flips
// above the text (`tooltip-card--above`) when there is no room below inside
// the nearest clipping ancestor (`overflow: hidden` / `auto` / `scroll` pane),
// where it would be cut off — unless the `above` value keeps it there.
//
// Markup: `data-controller="truncated-tooltip"` on the `.tooltip-wrap`
// element, `data-truncated-tooltip-target="text"` on the clipped element,
// `data-truncated-tooltip-target="card"` (optional) on the `.tooltip-card`.
// The card may instead sit in a nested `.tooltip-wrap` inside the controller
// element — a small hover zone rather than the whole text; suppression then
// lands on that nested wrap. With the `ellipsis` value that `zone` target is
// positioned over the ellipsis a line clamp draws (see #_placeZone).
export default class extends Controller {
  static targets = ['text', 'card', 'zone']
  static values = {
    // Keep the card above the text (`tooltip-card--above` in the markup)
    // even when there is room below; default false — the card opens below
    // and only flips up when it would be clipped
    above: Boolean,
    // Pin the `zone` target over the ellipsis of a clamped `text` target
    ellipsis: Boolean
  }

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
    const clipped = el.scrollHeight > el.clientHeight || el.scrollWidth > el.clientWidth
    // Suppression goes to the wrap the card opens from: the controller
    // element, or the nested hover zone the card lives in
    const wrap = (this.hasCardTarget && this.cardTarget.closest('.tooltip-wrap')) || this.element
    wrap.classList.toggle('tooltip-suppressed', !clipped)
    if (!clipped) return

    if (this.ellipsisValue && this.hasZoneTarget) this._placeZone(this.zoneTarget)
    if (!this.hasCardTarget || this.aboveValue) return

    const card = this.cardTarget
    const clip = this._clipAncestor()
    if (!clip) return
    // The card sits mt-1.5 (6px) below the wrap when it is not flipped
    const roomBelow = clip.getBoundingClientRect().bottom - this.element.getBoundingClientRect().bottom
    card.classList.toggle('tooltip-card--above', roomBelow < card.offsetHeight + 6)
  }

  // Puts the zone over the ellipsis a line clamp draws. The clamp puts it
  // right after the last word that fits, not at the block's right edge, so
  // CSS can't reach it: the visible text is a prefix of the text node, found
  // by bisecting on the characters' rects, and the ellipsis is as wide as
  // the font's "…" glyph.
  _placeZone(zone) {
    const text = this.textTarget
    const node = text.firstChild
    if (!node || node.nodeType !== Node.TEXT_NODE) return

    const box = text.getBoundingClientRect()
    const range = document.createRange()
    const inside = (index) => {
      range.setStart(node, index - 1)
      range.setEnd(node, index)
      const rect = range.getBoundingClientRect()
      return rect.top >= box.top - 1 && rect.bottom <= box.bottom + 1 && rect.right <= box.right + 1
    }
    let lo = 0
    let hi = node.length
    while (lo < hi) {
      const mid = Math.ceil((lo + hi) / 2)
      if (inside(mid)) lo = mid
      else hi = mid - 1
    }
    if (lo === 0) return

    range.setStart(node, lo - 1)
    range.setEnd(node, lo)
    const last = range.getBoundingClientRect()
    const probe = document.createElement('span')
    probe.textContent = '…'
    probe.style.cssText = 'position:absolute;visibility:hidden;white-space:nowrap'
    this.element.append(probe)
    const width = probe.getBoundingClientRect().width
    probe.remove()

    const origin = this.element.getBoundingClientRect()
    zone.style.left = `${last.right - origin.left}px`
    zone.style.top = `${last.top - origin.top}px`
    zone.style.width = `${width}px`
    zone.style.height = `${last.height}px`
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
