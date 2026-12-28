import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["source", "button", "label", "icon", "successIcon"]
  static values = {
    text: String,
    url: String,
    sourceSelector: String,
    sourceContainer: String,
    preserveWhitespace: Boolean,
    successText: { type: String, default: "Copied" },
  }

  copy() {
    const normalize = (value) => (this.preserveWhitespaceValue ? value : value.trim())
    const externalSource =
      this.sourceSelectorValue && this.sourceContainerValue
        ? this.element.closest(this.sourceContainerValue)?.querySelector(this.sourceSelectorValue)
        : null
    const source = externalSource || (this.hasSourceTarget ? this.sourceTarget : null)
    const text = normalize(this.textValue) || (source ? normalize(source.value ?? source.textContent ?? "") : "")

    if (!text) return

    const done = () => this._showFeedback()

    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard
        .writeText(text)
        .then(done)
        .catch(() => this._fallbackCopy(text, done))
    } else {
      this._fallbackCopy(text, done)
    }
  }

  copyFromUrl() {
    const url = this.urlValue
    if (!url) return

    fetch(url)
      .then((r) => r.text())
      .then((text) => {
        const done = () => this._showFeedback()
        if (navigator.clipboard && window.isSecureContext) {
          navigator.clipboard
            .writeText(text)
            .then(done)
            .catch(() => this._fallbackCopy(text, done))
        } else {
          this._fallbackCopy(text, done)
        }
      })
      .catch(() => {})
  }

  _fallbackCopy(text, callback) {
    const previousFocus = document.activeElement
    const el = document.createElement("textarea")
    el.value = text
    el.style.cssText = "position:fixed;top:0;left:0;opacity:0;pointer-events:none"
    document.body.appendChild(el)
    el.focus()
    el.select()
    let copied = false
    try {
      copied = document.execCommand("copy")
    } catch (_) {}
    document.body.removeChild(el)
    if (previousFocus?.isConnected) previousFocus.focus({ preventScroll: true })
    if (copied) callback()
  }

  _showFeedback() {
    clearTimeout(this.feedbackTimer)
    this.dispatch("copied")
    const btn = this.element.querySelector(".tooltip-wrap") || this.element
    btn.classList.add("tooltip-suppressed")
    if (this.hasIconTarget) this.iconTarget.hidden = true
    if (this.hasSuccessIconTarget) this.successIconTarget.hidden = false

    if (this.hasLabelTarget) {
      const tip = this.labelTarget
      tip.style.opacity = "1"
    }
    this.feedbackTimer = setTimeout(() => this._resetFeedback(), 2000)
  }

  _resetFeedback() {
    const btn = this.element.querySelector(".tooltip-wrap") || this.element
    btn.classList.remove("tooltip-suppressed")
    if (this.hasLabelTarget) this.labelTarget.style.opacity = ""
    if (this.hasIconTarget) this.iconTarget.hidden = false
    if (this.hasSuccessIconTarget) this.successIconTarget.hidden = true
  }

  disconnect() {
    clearTimeout(this.feedbackTimer)
    this._resetFeedback()
  }
}
