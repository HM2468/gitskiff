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
// With a `card` target the card is also placed on every check, inside the
// nearest clipping ancestor (`overflow: hidden` / `auto` / `scroll` pane),
// where it would be cut off: below the text; above it (`tooltip-card--above`)
// when there is no room below; and when neither side holds it, on the side
// with more room, slid along (`--tooltip-card-shift`) so its edge meets the
// pane's — it then covers the rows in between. A card taller than the pane
// itself is capped to the pane's height and scrolls (`tooltip-card--scroll`).
//
// Markup: `data-controller="truncated-tooltip"` on the `.tooltip-wrap`
// element, `data-truncated-tooltip-target="text"` on the clipped element,
// `data-truncated-tooltip-target="card"` (optional) on the `.tooltip-card`.
// The card may instead sit in a nested `.tooltip-wrap` inside the controller
// element — a small hover zone rather than the whole text; suppression then
// lands on that nested wrap.

// The card's distance from the wrap it opens from (mt-1.5 / mb-1.5,
// modules/tooltips.css), and the distance it keeps to the pane's edge once
// it is slid against it
const CARD_GAP = 6
const CARD_EDGE = 4

export default class extends Controller {
  static targets = ['text', 'card']
  static values = { more: Boolean }

  connect() {
    this.viewportCard = this.hasCardTarget && this.element.closest('[data-viewport-tooltips]') ? this.cardTarget : null
    this.update = () => this._update()
    if (this.viewportCard) {
      this.viewportCard.popover = 'manual'
      this.hideCard = () => {
        if (this.viewportCard.matches(':popover-open')) this.viewportCard.hidePopover()
      }
      this.element.addEventListener('mouseleave', this.hideCard)
      window.addEventListener('resize', this.update)
    }
    // A pane that scrolls under a resting pointer carries the wrap — and the
    // card with it — toward its edge. Scroll events do not bubble, but they
    // capture: one listener re-places the card of the wrap under the pointer
    this.onScroll = () => { if (this.element.matches(':hover')) this.update() }
    this.observer = new ResizeObserver(this.update)
    this.observer.observe(this.textTarget)
    if (this.hasCardTarget) this.observer.observe(this.cardTarget)
    // The card is measured where the pointer finds it: the page may have
    // scrolled since the last resize
    this.element.addEventListener('mouseenter', this.update)
    document.addEventListener('scroll', this.onScroll, { capture: true, passive: true })
    this.update()
  }

  disconnect() {
    if (this.viewportCard) {
      this.element.removeEventListener('mouseleave', this.hideCard)
      window.removeEventListener('resize', this.update)
      this.hideCard()
      this.viewportCard.removeAttribute('popover')
    }
    this.observer?.disconnect()
    this.observer = null
    this.element.removeEventListener('mouseenter', this.update)
    document.removeEventListener('scroll', this.onScroll, true)
  }

  _update() {
    const el = this.textTarget
    const clipped = this.moreValue || el.scrollHeight > el.clientHeight || el.scrollWidth > el.clientWidth
    // Suppression goes to the wrap the card opens from: the controller
    // element, or the nested hover zone the card lives in
    const wrap = (this.hasCardTarget && this.cardTarget.closest('.tooltip-wrap')) || this.element
    wrap.classList.toggle('tooltip-suppressed', !clipped)
    if (this.viewportCard) {
      if (clipped && wrap.matches(':hover') && wrap.isConnected) this._placeInViewport(this.viewportCard, wrap)
      else this.hideCard()
    } else if (clipped && this.hasCardTarget) {
      this._place(this.cardTarget)
    }
  }

  // A top-layer card can extend over the diff without clipping at the scroll pane.
  _placeInViewport(card, wrap) {
    const anchor = wrap.getBoundingClientRect()
    const pane = this._clipAncestor()?.getBoundingClientRect()
    if (pane && (anchor.bottom <= pane.top || anchor.top >= pane.bottom)) {
      this.hideCard()
      return
    }
    const viewport = document.documentElement
    const left = Math.max(CARD_EDGE, anchor.left)
    card.style.left = `${left}px`
    card.style.setProperty('--tooltip-room-right', `${Math.max(0, viewport.clientWidth - left - CARD_EDGE)}px`)
    if (!card.matches(':popover-open')) card.showPopover()
    const below = Math.max(0, viewport.clientHeight - anchor.bottom - CARD_EDGE)
    const above = Math.max(0, anchor.top - CARD_EDGE)
    const opensAbove = card.scrollHeight > below && above > below
    card.style.maxHeight = `${opensAbove ? above : below}px`
    card.style.top = `${opensAbove ? anchor.top - card.offsetHeight : anchor.bottom}px`
    card.classList.toggle('tooltip-card--scroll', card.scrollHeight > card.clientHeight)
  }

  _place(card) {
    // Measured where the stylesheet puts it: below the wrap it opens from,
    // neither capped nor slid
    card.classList.remove('tooltip-card--above', 'tooltip-card--scroll')
    card.style.removeProperty('--tooltip-card-max-height')
    card.style.removeProperty('--tooltip-card-shift')
    const clip = this._clipAncestor()
    if (!clip) return

    const clipRect = clip.getBoundingClientRect()
    // The pane's inner box, inside its border: the room there is what counts
    const paneTop = clipRect.top + clip.clientTop
    const paneBottom = paneTop + clip.clientHeight
    // The positioned wrap the card opens from (the controller element, or
    // the nested hover zone the card lives in)
    const anchorRect = (card.offsetParent || this.element).getBoundingClientRect()
    const height = card.offsetHeight
    const roomBelow = paneBottom - anchorRect.bottom - CARD_GAP
    const roomAbove = anchorRect.top - paneTop - CARD_GAP
    // Below when it fits there; else above when it fits there; else the side
    // with more room, slid to the pane's edge below
    const above = height > roomBelow && (height <= roomAbove || roomAbove > roomBelow)
    card.classList.toggle('tooltip-card--above', above)

    // Taller than the pane: capped to its inner height, scrolling
    const innerHeight = clip.clientHeight - 2 * CARD_EDGE
    const shownHeight = Math.min(height, innerHeight)
    if (height > innerHeight) {
      card.style.setProperty('--tooltip-card-max-height', `${innerHeight}px`)
      card.classList.add('tooltip-card--scroll')
    }
    // The card runs past the pane's edge: slid back in, keeping CARD_EDGE
    const overflow = above
      ? paneTop + CARD_EDGE - (anchorRect.top - CARD_GAP - shownHeight)
      : anchorRect.bottom + CARD_GAP + shownHeight - (paneBottom - CARD_EDGE)
    if (overflow > 0) card.style.setProperty('--tooltip-card-shift', `${above ? overflow : -overflow}px`)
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
