import { Controller } from "@hotwired/stimulus"

// Renders an API v2 OpenAPI document (one tag, filtered server-side) with
// Swagger UI loaded from CDN once
const SWAGGER_UI_BASE = "https://cdn.jsdelivr.net/npm/swagger-ui-dist@5"

let loader = null

function loadSwaggerUI() {
  if (window.SwaggerUIBundle) return Promise.resolve()
  loader ||= new Promise((resolve, reject) => {
    const css = document.createElement("link")
    css.rel = "stylesheet"
    css.href = `${SWAGGER_UI_BASE}/swagger-ui.css`
    document.head.appendChild(css)

    const script = document.createElement("script")
    script.src = `${SWAGGER_UI_BASE}/swagger-ui-bundle.js`
    script.onload = resolve
    script.onerror = () => { loader = null; reject() }
    document.head.appendChild(script)
  })
  return loader
}

export default class extends Controller {
  static values = { spec: Object }

  async connect() {
    await loadSwaggerUI()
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
  }

  disconnect() {
    this.element.innerHTML = ""
  }
}
