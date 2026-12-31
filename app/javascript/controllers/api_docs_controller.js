import { Controller } from "@hotwired/stimulus"

// Renders an API v2 OpenAPI document (one tag, filtered server-side) with the
// vendored Swagger UI (vendor/javascript/swagger-ui, pinned version), loaded
// once on first use
let loader = null

// Swagger's highlighter writes inline colors. CSS variables keep already
// rendered examples in sync with the shared code palette on theme changes.
const codePalette = {
  hljs: { color: "var(--syn-text)", background: "var(--editor-code-bg)" },
  "hljs-attr": { color: "var(--syn-attr)" },
  "hljs-string": { color: "var(--syn-string)" },
  "hljs-number": { color: "var(--syn-number)" },
  "hljs-literal": { color: "var(--syn-constant)" },
  "hljs-keyword": { color: "var(--syn-keyword)" },
  "hljs-built_in": { color: "var(--syn-function)" },
  "hljs-variable": { color: "var(--syn-variable)" },
  "hljs-comment": { color: "var(--syn-comment)" },
}

const gitSkiffSwaggerPlugin = () => ({
  rootInjects: { syntaxHighlighting: { styles: { gitskiff: codePalette } } },
  statePlugins: {
    layout: {
      wrapActions: {
        // The page already shows one tag. Only individual operations collapse.
        show: (original) => (path, shown) => original(path, path?.[0] === "operations-tag" ? true : shown),
      },
    },
  },
  wrapComponents: {
    Select: (Original, { React }) => {
      function ParameterDropdown({
        allowedValues,
        allowEmptyValue = true,
        disabled,
        value,
        onChange,
        className,
        title,
      }) {
        const trigger = React.useRef(null)
        const [selected, setSelected] = React.useState(value ?? "")
        React.useEffect(() => setSelected(value ?? ""), [value])

        const options = Array.from(allowedValues, (entry) => [String(entry), String(entry)])
        if (allowEmptyValue) options.unshift(["", "--"])
        const selectedIndex = Math.max(
          0,
          options.findIndex(([key]) => key === String(selected))
        )
        const close = () => {
          document.dispatchEvent(new CustomEvent("dropdown:close-all"))
          trigger.current?.focus()
        }
        const h = React.createElement

        return h(
          "div",
          {
            className: "api-docs-parameter-dropdown relative inline-block max-w-full align-top",
            "data-controller": "dropdown",
            onKeyDown: (event) => {
              if (event.key === "Escape" && trigger.current?.getAttribute("aria-expanded") === "true") {
                event.stopPropagation()
                close()
              }
            },
          },
          h(
            "button",
            {
              ref: trigger,
              type: "button",
              className: `form-input flex items-center justify-between gap-2 text-left ${className || ""}`,
              disabled,
              title,
              "aria-expanded": false,
              "aria-invalid": className === "invalid" || undefined,
              "data-action": "click->dropdown#toggle",
            },
            h("span", { className: "min-w-0 truncate" }, options[selectedIndex]?.[1]),
            h("i", { className: "ri-arrow-down-s-fill dropdown-caret shrink-0", "aria-hidden": true })
          ),
          h(
            "div",
            {
              className: "dropdown-menu dropdown-menu-w-sm left-0 top-full hidden max-h-64 overflow-y-auto",
              "data-dropdown-target": "menu",
            },
            options.map(([key, label], index) =>
              h(
                "button",
                {
                  key: index,
                  type: "button",
                  className: index === selectedIndex ? "dropdown-item selected" : "dropdown-item",
                  disabled,
                  onClick: () => {
                    setSelected(key)
                    onChange?.(key)
                    close()
                  },
                },
                label
              )
            )
          )
        )
      }

      return (props) =>
        React.createElement(props.multiple || !props.allowedValues ? Original : ParameterDropdown, props)
    },
    contentType:
      (Original, { React }) =>
      (props) => {
        const singleType = props.contentTypes?.size === 1
        // Keep Swagger's content type component mounted so it still initializes
        // the request Content-Type and response Accept values.
        return React.createElement(
          React.Fragment,
          null,
          React.createElement(
            "div",
            { hidden: singleType, className: singleType ? undefined : "contents" },
            React.createElement(Original, props)
          ),
          singleType && React.createElement("span", { className: "api-docs-media-type" }, props.contentTypes.first())
        )
      },
  },
})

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
    script.onerror = () => {
      loader = null
      reject()
    }
    document.head.appendChild(script)
  })
  return loader
}

export default class extends Controller {
  static values = {
    spec: Object,
    copyText: String,
    copiedText: String,
    chooseFileText: String,
    noFileText: String,
    scriptUrl: String,
    styleUrl: String,
  }

  async connect() {
    this.element.addEventListener("click", this.showCopied, true)
    await loadSwaggerUI(this.scriptUrlValue, this.styleUrlValue)
    if (!this.element.isConnected) return

    window.SwaggerUIBundle({
      spec: this.specValue,
      domNode: this.element,
      plugins: [gitSkiffSwaggerPlugin],
      syntaxHighlight: { activated: true, theme: "gitskiff" },
      deepLinking: true,
      docExpansion: "list",
      // Components are shared across tags; hide the full schema list
      defaultModelsExpandDepth: -1,
      persistAuthorization: true,
      // Parameter inputs are editable right away instead of greyed out
      // until "Try it out" is clicked
      tryItOutEnabled: true,
    })
    // The servers bar renders after onComplete and may re-render later
    this.addBaseUrlCopy()
    this.enhanceFileInputs()
    this.enhanceResponses()
    this.observer = new MutationObserver(() => {
      this.addBaseUrlCopy()
      this.enhanceFileInputs()
      this.enhanceResponses()
    })
    this.observer.observe(this.element, { childList: true, characterData: true, subtree: true })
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

    const wrap = this.buildCopyButton()
    wrap.dataset.clipboardTextValue = select.value
    row.appendChild(wrap)
  }

  // Marks status cells with their class (2xx, 4xx…) and the two response
  // blocks, so the stylesheet can color, order and frame them
  enhanceResponses() {
    this.element.querySelectorAll("td.response-col_status:not(.col_header)").forEach((cell) => {
      cell.dataset.statusClass = cell.textContent.trim().charAt(0)
    })
    // Swagger renders these headings and their content after each Execute.
    this.element.querySelectorAll(".live-responses-table h5").forEach((heading) => {
      const kind = { "Response headers": "headers", "Response body": "body" }[heading.textContent]
      const block = heading.parentElement
      if (!kind || block.classList.contains("api-docs-response-block")) return

      block.classList.add("api-docs-response-block", `api-docs-response-${kind}`)
      // The body comes with Swagger's own copy button
      if (kind !== "headers") return

      const copy = this.buildCopyButton()
      copy.dataset.clipboardSourceSelectorValue = "pre.microlight"
      copy.dataset.clipboardSourceContainerValue = ".api-docs-response-headers"
      copy.dataset.clipboardPreserveWhitespaceValue = "true"
      block.appendChild(copy)
    })
  }

  buildCopyButton() {
    const wrap = document.createElement("div")
    wrap.className = "copy-to-clipboard"
    wrap.dataset.controller = "clipboard"
    const button = document.createElement("button")
    button.type = "button"
    button.title = this.copyTextValue
    button.setAttribute("aria-label", this.copyTextValue)
    button.dataset.action = "clipboard#copy"
    wrap.appendChild(button)
    return wrap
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
      translate: "-50% -100%",
    })
    document.body.appendChild(tip)

    this.copiedTip = tip
    this.copiedTimer = setTimeout(() => tip.remove(), 2000)
  }
}
