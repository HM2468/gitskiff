import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["source", "button", "label"]
  static values  = {
    text:        String,
    url:         String,
    successText: { type: String, default: "Copied" }
  }

  copy() {
    const text = this.textValue.trim()
      || (this.hasSourceTarget ? (this.sourceTarget.value || this.sourceTarget.textContent.trim()) : "")

    if (!text) return

    const done = () => this._showFeedback()

    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(text).then(done).catch(() => this._fallbackCopy(text, done))
    } else {
      this._fallbackCopy(text, done)
    }
  }

  copyFromUrl() {
    const url = this.urlValue
    if (!url) return

    fetch(url)
      .then(r => r.text())
      .then(text => {
        const done = () => this._showFeedback()
        if (navigator.clipboard && window.isSecureContext) {
          navigator.clipboard.writeText(text).then(done).catch(() => this._fallbackCopy(text, done))
        } else {
          this._fallbackCopy(text, done)
        }
      })
      .catch(() => {})
  }

  _fallbackCopy(text, callback) {
    const el = document.createElement("textarea")
    el.value = text
    el.style.cssText = "position:fixed;top:0;left:0;opacity:0;pointer-events:none"
    document.body.appendChild(el)
    el.focus()
    el.select()
    try { document.execCommand("copy") } catch (_) {}
    document.body.removeChild(el)
    callback()
  }

  _showFeedback() {
    this.dispatch("copied")
    const btn = this.element.querySelector(".tooltip-wrap") || this.element
    btn.classList.add("tooltip-suppressed")

    if (this.hasLabelTarget) {
      const tip = this.labelTarget
      tip.style.opacity = "1"
      setTimeout(() => {
        tip.style.opacity = ""
        btn.classList.remove("tooltip-suppressed")
      }, 2000)
    } else {
      setTimeout(() => btn.classList.remove("tooltip-suppressed"), 2000)
    }
  }
}
