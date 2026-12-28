import { Controller } from "@hotwired/stimulus"

const SELECTOR = ".prose .markdown-code-block > pre"

// Controls come from a trusted application template, never from user Markdown.
export default class extends Controller {
  connect() {
    this.controls = new Map()
    this.observer = new MutationObserver((mutations) => {
      for (const [pre, header] of this.controls) {
        if (!this.element.contains(pre) || header.parentElement !== pre.parentElement) this.remove(pre)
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
      const header = template.content.firstElementChild.cloneNode(true)
      header.querySelector(".code-block-label").textContent = pre.dataset.codeLanguage || "text"
      pre.before(header)
      this.controls.set(pre, header)
    }
  }

  remove(pre) {
    this.controls.get(pre).remove()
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
