import { Controller } from "@hotwired/stimulus"

// Renders an API v2 OpenAPI document (one tag, filtered server-side) with the
// vendored Swagger UI (vendor/javascript/swagger-ui, pinned version), loaded
// once on first use
let loader = null

function loadSwaggerUI(scriptUrl, styleUrl) {
  if (window.SwaggerUIBundle) return Promise.resolve()
  loader ||= new Promise((resolve, reject) => {
    const css = document.createElement("link")
    css.rel = "stylesheet"
    css.href = styleUrl
    document.head.appendChild(css)

    const script = document.createElement("script")
    script.src = scriptUrl
    script.onload = resolve
    script.onerror = () => { loader = null; reject() }
    document.head.appendChild(script)
  })
  return loader
}

export default class extends Controller {
  static values = {
    spec: Object, copyText: String, copiedText: String, chooseFileText: String, noFileText: String,
    scriptUrl: String, styleUrl: String
  }

  async connect() {
    this.element.addEventListener("click", this.showCopied, true)
    await loadSwaggerUI(this.scriptUrlValue, this.styleUrlValue)
    if (!this.element.isConnected) return

    window.SwaggerUIBundle({
      spec: this.specValue,
      domNode: this.element,
      deepLinking: true,
      // Components are shared across tags; hide the full schema list
      defaultModelsExpandDepth: -1,
      persistAuthorization: true,
      // Parameter inputs are editable right away instead of greyed out
      // until "Try it out" is clicked
      tryItOutEnabled: true
    })
    // The servers bar renders after onComplete and may re-render later
    this.addBaseUrlCopy()
    this.enhanceFileInputs()
    this.observer = new MutationObserver(() => {
      this.addBaseUrlCopy()
      this.enhanceFileInputs()
    })
    this.observer.observe(this.element, { childList: true, subtree: true })
  }

  // Copy button after the base URL, shaped like Swagger's own copy buttons so
  // it shares their styling and the "Copied" tip; the app clipboard controller
  // does the copying
  addBaseUrlCopy() {
    const select = this.element.querySelector(".scheme-container .servers select")
    const row = this.element.querySelector(".scheme-container .servers-title")?.parentElement
    if (!select || !row) return

    const existing = row.querySelector(":scope > .copy-to-clipboard")
    if (existing) {
      existing.dataset.clipboardTextValue = select.value
      return
    }

    const wrap = document.createElement("div")
    wrap.className = "copy-to-clipboard"
    wrap.dataset.controller = "clipboard"
    wrap.dataset.clipboardTextValue = select.value

    const button = document.createElement("button")
    button.type = "button"
    button.title = this.copyTextValue
    button.setAttribute("aria-label", this.copyTextValue)
    button.dataset.action = "clipboard#copy"
    wrap.appendChild(button)
    row.appendChild(wrap)
  }

  // A native file input labels itself in the browser's language ("选择文件");
  // keep the docs in English by hiding it behind an app button + file name.
  // The picker is a sibling of the React-owned input, so pickers whose input
  // was re-rendered away are dropped and new inputs get a fresh one.
  enhanceFileInputs() {
    this.element.querySelectorAll(".api-docs-file-picker").forEach((picker) => {
      if (!picker.previousElementSibling?.matches("input[type=file]")) picker.remove()
    })
    this.element.querySelectorAll("input[type=file]:not(.api-docs-file-input)").forEach((input) => {
      input.classList.add("api-docs-file-input")

      const picker = document.createElement("div")
      picker.className = "api-docs-file-picker"
      const button = document.createElement("button")
      button.type = "button"
      button.className = "btn btn-secondary btn-sm"
      button.textContent = this.chooseFileTextValue
      button.addEventListener("click", () => input.click())
      const name = document.createElement("span")
      name.className = "api-docs-file-name"
      const showName = () => {
        name.textContent = input.files?.[0]?.name || this.noFileTextValue
        name.title = name.textContent
      }
      input.addEventListener("change", showName)
      showName()

      picker.append(button, name)
      input.after(picker)
    })
  }

  disconnect() {
    this.element.removeEventListener("click", this.showCopied, true)
    this.observer?.disconnect()
    this.copiedTip?.remove()
    this.element.innerHTML = ""
  }

  // Swagger UI copies silently and stops the click from bubbling, so this
  // listens in the capture phase and flashes the app's "Copied" tooltip. The
  // tip lives on <body> with fixed positioning: Swagger's own CSS (loaded
  // last, forcing position: static on the path button) can't displace it.
  showCopied = (event) => {
    const button = event.target.closest(".copy-to-clipboard")
    if (!button) return

    this.copiedTip?.remove()
    clearTimeout(this.copiedTimer)

    const rect = button.getBoundingClientRect()
    const tip = document.createElement("span")
    tip.className = "tooltip-tip tooltip-tip--visible"
    tip.textContent = this.copiedTextValue
    Object.assign(tip.style, {
      position: "fixed",
      left: `${rect.left + rect.width / 2}px`,
      top: `${rect.top - 6}px`,
      bottom: "auto",
      margin: "0",
      translate: "-50% -100%"
    })
    document.body.appendChild(tip)

    this.copiedTip = tip
    this.copiedTimer = setTimeout(() => tip.remove(), 2000)
  }
}
