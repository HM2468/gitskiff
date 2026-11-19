import { Controller } from "@hotwired/stimulus"

// Submenu of a dropdown item (avatar menu → Language / Theme), forgiving
// to the pointer: it opens on hover intent, stays open for a grace period
// after the pointer slips out, and while one submenu is open a sibling
// only takes over once the pointer rests on it — so a diagonal move toward
// the open panel across other rows never swaps or drops it. A click or the
// keyboard (Enter / Space / ArrowLeft, Escape / ArrowRight) toggles it too.
//
//   <div class="relative" data-controller="submenu">
//     <button type="button" class="dropdown-item" data-submenu-target="trigger"
//             data-action="submenu#toggle keydown->submenu#triggerKey">…</button>
//     <div class="hidden …" data-submenu-target="panel"
//          data-action="keydown->submenu#panelKey">…</div>
//   </div>
const OPEN_DELAY = 80     // hover intent
const SWITCH_DELAY = 300  // a sibling submenu is open
const CLOSE_DELAY = 400   // grace after the pointer leaves

const openSubmenus = new WeakMap() // parent element → its open submenu

export default class extends Controller {
  static targets = ["trigger", "panel"]

  connect() {
    this.group = this.element.parentElement
    this.onEnter = this.onEnter.bind(this)
    this.onLeave = this.onLeave.bind(this)
    this.onMenuClose = () => this.close()
    this.element.addEventListener("pointerenter", this.onEnter)
    this.element.addEventListener("pointerleave", this.onLeave)
    this.menu = this.element.closest(".dropdown-menu")
    this.menu?.addEventListener("dropdown:close", this.onMenuClose)
    this.triggerTarget.setAttribute("aria-haspopup", "menu")
    this.triggerTarget.setAttribute("aria-expanded", "false")
  }

  disconnect() {
    this.clearTimers()
    this.element.removeEventListener("pointerenter", this.onEnter)
    this.element.removeEventListener("pointerleave", this.onLeave)
    this.menu?.removeEventListener("dropdown:close", this.onMenuClose)
    if (openSubmenus.get(this.group) === this) openSubmenus.delete(this.group)
  }

  get isOpen() {
    return !this.panelTarget.classList.contains("hidden")
  }

  onEnter(event) {
    if (event.pointerType === "touch") return // touch toggles on tap
    clearTimeout(this.closeTimer)
    if (this.isOpen) return
    const sibling = openSubmenus.get(this.group)
    const delay = sibling && sibling !== this ? SWITCH_DELAY : OPEN_DELAY
    clearTimeout(this.openTimer)
    this.openTimer = setTimeout(() => this.open(), delay)
  }

  onLeave(event) {
    if (event.pointerType === "touch") return
    clearTimeout(this.openTimer)
    if (this.isOpen) this.closeTimer = setTimeout(() => this.close(), CLOSE_DELAY)
  }

  toggle(event) {
    event.preventDefault()
    event.stopPropagation() // a click inside the menu must not close it
    this.clearTimers()
    this.isOpen ? this.close() : this.open()
  }

  triggerKey(event) {
    if (![ "Enter", " ", "ArrowLeft" ].includes(event.key)) return
    event.preventDefault()
    this.open()
    this.items()[0]?.focus()
  }

  panelKey(event) {
    const items = this.items()
    const index = items.indexOf(document.activeElement)
    if (event.key === "Escape" || event.key === "ArrowRight") {
      event.preventDefault()
      event.stopPropagation()
      this.close()
      this.triggerTarget.focus()
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      const step = event.key === "ArrowDown" ? 1 : -1
      items[(index + step + items.length) % items.length]?.focus()
    }
  }

  open() {
    this.clearTimers()
    const sibling = openSubmenus.get(this.group)
    if (sibling && sibling !== this) sibling.close()
    this.panelTarget.classList.remove("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "true")
    openSubmenus.set(this.group, this)
  }

  close() {
    this.clearTimers()
    this.panelTarget.classList.add("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "false")
    if (openSubmenus.get(this.group) === this) openSubmenus.delete(this.group)
  }

  items() {
    return [ ...this.panelTarget.querySelectorAll("button:not([disabled]), a[href]") ]
  }

  clearTimers() {
    clearTimeout(this.openTimer)
    clearTimeout(this.closeTimer)
  }
}
