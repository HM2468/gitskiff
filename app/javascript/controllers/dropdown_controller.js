import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu"]
  static values  = { hover: { type: Boolean, default: false } }

  connect() {
    if (this.hoverValue) {
      this._hideTimer = null
      this._mouseenter = () => {
        clearTimeout(this._hideTimer)
        this.menuTarget.classList.remove("hidden")
      }
      this._mouseleave = (event) => {
        const to = event.relatedTarget
        if (to && (this.element.contains(to) || this.menuTarget.contains(to))) return
        this._hideTimer = setTimeout(() => this.menuTarget.classList.add("hidden"), 500)
      }
      this._menuMouseenter = () => {
        clearTimeout(this._hideTimer)
      }
      this._menuMouseleave = (event) => {
        const to = event.relatedTarget
        if (to && this.element.contains(to)) return
        this._hideTimer = setTimeout(() => this.menuTarget.classList.add("hidden"), 500)
      }
      this.element.addEventListener("mouseenter", this._mouseenter)
      this.element.addEventListener("mouseleave", this._mouseleave)
      this.menuTarget.addEventListener("mouseenter", this._menuMouseenter)
      this.menuTarget.addEventListener("mouseleave", this._menuMouseleave)
    } else {
      this._outsideClick = this.hide.bind(this)
      document.addEventListener("click", this._outsideClick)
    }
  }

  disconnect() {
    if (this.hoverValue) {
      clearTimeout(this._hideTimer)
      this.element.removeEventListener("mouseenter", this._mouseenter)
      this.element.removeEventListener("mouseleave", this._mouseleave)
      this.menuTarget.removeEventListener("mouseenter", this._menuMouseenter)
      this.menuTarget.removeEventListener("mouseleave", this._menuMouseleave)
    } else {
      document.removeEventListener("click", this._outsideClick)
    }
  }

  toggle(event) {
    event?.stopPropagation()
    this.menuTarget.classList.toggle("hidden")
  }

  hide(event) {
    if (this.element.contains(event.target)) return
    this.menuTarget.classList.add("hidden")
  }
}
