import { Controller } from "@hotwired/stimulus"

const SELECTOR = ".prose .markdown-code-block > pre"

// Controls come from a trusted application template, never from user Markdown.
export default class extends Controller {
  connect() {
    this.controls = new Map()
    this.observer = new MutationObserver(mutations => {
      for (const [pre, record] of this.controls) {
        if (!this.element.contains(pre) || record.control.parentElement !== pre.parentElement) this.remove(pre)
      }
      for (const mutation of mutations) {
        for (const node of mutation.addedNodes) {
          if (node.nodeType === Node.ELEMENT_NODE) this.discover(node)
        }
      }
    })
    this.beforeCache = () => this.stop()
    this.resume = () => this.start()
    document.addEventListener("turbo:before-cache", this.beforeCache)
    document.addEventListener("turbo:load", this.resume)
    this.start()
  }

  start() {
    this.observer.observe(this.element, { childList: true, subtree: true })
    this.discover(this.element)
  }

  discover(node) {
    const template = document.querySelector("body > template[data-markdown-code-controls]")
    if (!template) return
    const blocks = [...node.querySelectorAll(SELECTOR)]
    if (node.matches(SELECTOR)) blocks.unshift(node)
    for (const pre of blocks) {
      if (this.controls.has(pre)) continue
      const control = template.content.firstElementChild.cloneNode(true)
      const events = new AbortController()
      control.classList.add("markdown-code-copy")
      control.dataset.clipboardTextValue = pre.textContent
      // Capture supplies the latest source before the shared clipboard action.
      control.addEventListener("click", () => {
        control.dataset.clipboardTextValue = pre.textContent
      }, { capture: true, signal: events.signal })
      pre.after(control)
      this.controls.set(pre, { control, events })
    }
  }

  remove(pre) {
    const record = this.controls.get(pre)
    record.events.abort()
    record.control.remove()
    this.controls.delete(pre)
  }

  stop() {
    this.observer.disconnect()
    for (const pre of this.controls.keys()) this.remove(pre)
  }

  disconnect() {
    this.stop()
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    document.removeEventListener("turbo:load", this.resume)
  }
}
