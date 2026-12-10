import { Controller } from "@hotwired/stimulus"

// Shared dropdown controller used app-wide. Two independent, opt-in options
// on top of the default (pure-CSS, unchanged) behavior:
//
//   data-dropdown-portal-value="true"
//     Reparents the menu to <body> while open and switches it to
//     `position: fixed`, so it escapes any ancestor's `overflow:hidden` /
//     `overflow-x-auto` clipping (e.g. a scrollable table wrapper) and
//     renders above every other element.
//
//   data-dropdown-dir-value="<key>"
//     Only takes effect together with `portal="true"`. Once the menu is
//     moved to <body>, its original CSS positioning classes (left-0,
//     right-0, bottom-full, etc., relative to the trigger's old parent) no
//     longer apply, so JS has to place it instead — `dir` picks where,
//     named after clock positions around the trigger (trigger = center of
//     the clock):
//       "12"    above, horizontally centered
//       "1:30"  above, right edge aligned with the trigger's right edge
//       "3"     to the right, vertically centered
//       "4:30"  below, right edge aligned with the trigger's right edge
//       "6"     below, horizontally centered
//       "7:30"  below, left edge aligned with the trigger's left edge
//       "9"     to the left, vertically centered
//       "11:30" above, left edge aligned with the trigger's left edge
//     Without `portal`, the menu never leaves its normal DOM position, so
//     `dir` has nothing to do — positioning stays entirely CSS-driven, no
//     JS involved, exactly like before `dir`/`portal` existed.
const DIRECTIONS = {
  "12":    (t, m, margin) => ({ top: t.top - m.height - margin,        left: t.left + t.width / 2 - m.width / 2 }),
  "1:30":  (t, m, margin) => ({ top: t.top - m.height - margin,        left: t.right - m.width }),
  "3":     (t, m, margin) => ({ top: t.top + t.height / 2 - m.height / 2, left: t.right + margin }),
  "4:30":  (t, m, margin) => ({ top: t.bottom + margin,                left: t.right - m.width }),
  "6":     (t, m, margin) => ({ top: t.bottom + margin,                left: t.left + t.width / 2 - m.width / 2 }),
  "7:30":  (t, m, margin) => ({ top: t.bottom + margin,                left: t.left }),
  "9":     (t, m, margin) => ({ top: t.top + t.height / 2 - m.height / 2, left: t.left - m.width - margin }),
  "11:30": (t, m, margin) => ({ top: t.top - m.height - margin,        left: t.left })
}
const DEFAULT_DIR = "1:30"

export default class extends Controller {
  static targets = ["menu"]
  static values  = {
    hover:  { type: Boolean, default: false },
    portal: { type: Boolean, default: false },
    dir:    { type: String,  default: "" }
  }

  connect() {
    // Cache a plain JS reference to the menu element. Portal mode moves it
    // under <body>, where Stimulus can no longer resolve `this.menuTarget`
    // (target lookup requires the element stay inside this controller's DOM
    // subtree), so every method below uses this cached reference instead.
    this._menuEl = this.menuTarget
    this._handleOtherOpen = this._handleOtherOpen.bind(this)
    this._handleCloseAll = this._handleCloseAll.bind(this)
    document.addEventListener("dropdown:open", this._handleOtherOpen)
    // Any page part may fold away under an open menu (the collapsing header)
    document.addEventListener("dropdown:close-all", this._handleCloseAll)
    // Escape in the menu's search box — an empty box announces it as
    // `search-box:escape` (search_box_controller) — closes the menu and hands
    // the focus back to its trigger
    this._closeOnSearchEscape = () => {
      this._close()
      this.element.querySelector('[data-action*="dropdown#toggle"]')?.focus()
    }
    this._menuEl.addEventListener("search-box:escape", this._closeOnSearchEscape)

    if (this.hoverValue) {
      this._hideTimer = null
      this._mouseenter = () => {
        clearTimeout(this._hideTimer)
        document.dispatchEvent(new CustomEvent("dropdown:open", { detail: { controller: this } }))
        this._menuEl.classList.remove("hidden")
      }
      this._mouseleave = (event) => {
        const to = event.relatedTarget
        if (to && (this.element.contains(to) || this._menuEl.contains(to))) return
        this._hideTimer = setTimeout(() => this._close(), 500)
      }
      this._menuMouseenter = () => {
        clearTimeout(this._hideTimer)
      }
      this._menuMouseleave = (event) => {
        const to = event.relatedTarget
        if (to && this.element.contains(to)) return
        this._hideTimer = setTimeout(() => this._close(), 500)
      }
      this.element.addEventListener("mouseenter", this._mouseenter)
      this.element.addEventListener("mouseleave", this._mouseleave)
      this._menuEl.addEventListener("mouseenter", this._menuMouseenter)
      this._menuEl.addEventListener("mouseleave", this._menuMouseleave)
    } else {
      this._outsideClick = this.hide.bind(this)
      document.addEventListener("click", this._outsideClick)
    }

    if (this.portalValue) {
      this._homeParent = this._menuEl.parentNode
      this._homeNextSibling = this._menuEl.nextSibling
    }
    this._reposition = this._reposition.bind(this)
  }

  disconnect() {
    document.removeEventListener("dropdown:open", this._handleOtherOpen)
    document.removeEventListener("dropdown:close-all", this._handleCloseAll)
    this._menuEl.removeEventListener("search-box:escape", this._closeOnSearchEscape)

    if (this.hoverValue) {
      clearTimeout(this._hideTimer)
      this.element.removeEventListener("mouseenter", this._mouseenter)
      this.element.removeEventListener("mouseleave", this._mouseleave)
      this._menuEl.removeEventListener("mouseenter", this._menuMouseenter)
      this._menuEl.removeEventListener("mouseleave", this._menuMouseleave)
    } else {
      document.removeEventListener("click", this._outsideClick)
    }

    if (this.portalValue) this._teardownPortal()
    this._unbindReposition()
  }

  toggle(event) {
    event?.stopPropagation()
    const willOpen = this._menuEl.classList.contains("hidden")

    if (!willOpen) {
      this._close()
      return
    }

    // Trigger clicks stop propagation, so other dropdown instances cannot
    // rely on their document click handler to close. Notify them explicitly
    // before this menu opens; portal dropdowns also get properly restored to
    // their original DOM position rather than merely being hidden in <body>.
    document.dispatchEvent(new CustomEvent("dropdown:open", { detail: { controller: this } }))
    this._menuEl.classList.remove("hidden")
    this.element.querySelector('[data-action*="dropdown#toggle"][aria-expanded]')?.setAttribute("aria-expanded", "true")

    if (this.portalValue) {
      this._openPortal()
      this._activateReposition()
    }
  }

  hide(event) {
    if (this.element.contains(event.target)) return
    if (this._menuEl.contains(event.target)) return
    this._close()
  }

  _handleOtherOpen(event) {
    if (event.detail?.controller === this || this._menuEl.classList.contains("hidden")) return
    this._close()
  }

  _handleCloseAll() {
    if (this._menuEl.classList.contains("hidden")) return
    this._close()
  }

  _close() {
    this._menuEl.classList.add("hidden")
    this.element.querySelector('[data-action*="dropdown#toggle"][aria-expanded]')?.setAttribute("aria-expanded", "false")
    // Submenus inside reset with their menu (submenu_controller)
    this._menuEl.dispatchEvent(new CustomEvent("dropdown:close"))
    if (this.portalValue) this._teardownPortal()
    this._unbindReposition()
  }

  // -- portal mode -----------------------------------------------------------

  _openPortal() {
    document.body.appendChild(this._menuEl)
    this._menuEl.style.position = "fixed"
    this._menuEl.style.zIndex = "1000"
  }

  _teardownPortal() {
    if (this._menuEl.parentNode === this._homeParent && this._menuEl.nextSibling === this._homeNextSibling) return

    this._menuEl.style.position = ""
    this._menuEl.style.top = ""
    this._menuEl.style.left = ""
    this._menuEl.style.right = ""
    this._menuEl.style.bottom = ""
    this._menuEl.style.zIndex = ""
    if (this._homeNextSibling) {
      this._homeParent.insertBefore(this._menuEl, this._homeNextSibling)
    } else {
      this._homeParent.appendChild(this._menuEl)
    }
  }

  // -- direction positioning ---------------------------------------------------

  _activateReposition() {
    this._reposition()
    window.addEventListener("resize", this._reposition)
    window.addEventListener("scroll", this._reposition, { passive: true, capture: true })
  }

  _unbindReposition() {
    window.removeEventListener("resize", this._reposition)
    window.removeEventListener("scroll", this._reposition, { capture: true })
  }

  _reposition() {
    if (this._menuEl.classList.contains("hidden")) return

    this._menuEl.style.position = "fixed"
    if (!this._menuEl.style.zIndex) this._menuEl.style.zIndex = "1000"

    const trigger = this.element.getBoundingClientRect()
    const menu    = this._menuEl.getBoundingClientRect()
    const margin  = 4

    const place = DIRECTIONS[this.dirValue] || DIRECTIONS[DEFAULT_DIR]
    let { top, left } = place(trigger, menu, margin)

    // Safety clamp: keep the menu fully on-screen regardless of direction.
    top  = Math.min(Math.max(top, margin), window.innerHeight - menu.height - margin)
    left = Math.min(Math.max(left, margin), window.innerWidth - menu.width - margin)

    this._menuEl.style.top    = `${top}px`
    this._menuEl.style.left   = `${left}px`
    this._menuEl.style.right  = ""
    this._menuEl.style.bottom = ""
  }
}
