import { Controller } from "@hotwired/stimulus"

// Attachment drop zone: files picked or dropped onto the zone submit the
// surrounding form right away.
export default class extends Controller {
  static targets = ["zone", "input"]
  static classes = ["over"]

  over(event) {
    event.preventDefault()
    this.zoneTarget.classList.add(...this.overClasses)
  }

  leave(event) {
    if (this.element.contains(event.relatedTarget)) return
    this.zoneTarget.classList.remove(...this.overClasses)
  }

  drop(event) {
    event.preventDefault()
    this.zoneTarget.classList.remove(...this.overClasses)
    const files = event.dataTransfer?.files
    if (!files?.length) return

    this.inputTarget.files = files
    this.submit()
  }

  submit() {
    if (this.inputTarget.files.length) this.element.requestSubmit()
  }
}
