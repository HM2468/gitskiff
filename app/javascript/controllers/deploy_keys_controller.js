import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["titleInput", "keyInput", "enabledInput", "errorMsg", "list", "emptyState"]
  static values  = { createUrl: String, deletePrefix: String, togglePrefix: String }

  async add() {
    this._clearError()
    const title   = this.titleInputTarget.value.trim()
    const key     = this.keyInputTarget.value.trim()
    const enabled = this.enabledInputTarget.checked

    if (!title || !key) {
      this._showError("Title and public key are required.")
      return
    }

    const body = new FormData()
    body.append("deploy_key[title]", title)
    body.append("deploy_key[key]", key)
    body.append("deploy_key[enabled]", enabled ? "1" : "0")

    const resp = await this._fetch(this.createUrlValue, "POST", body)
    const data = await resp.json()

    if (!resp.ok) {
      this._showError(data.error || "Failed to add deploy key.")
      return
    }

    this._insertItem(data.item)
    this.titleInputTarget.value = ""
    this.keyInputTarget.value   = ""
    this.enabledInputTarget.checked = false
    // Form and list are mutually exclusive — close the form to reveal the
    // list. close() re-shows every placeholder including the empty state,
    // so hide that afterwards.
    this.application.getControllerForElementAndIdentifier(this.element, "collapse")?.close()
    this._hideEmptyState()
  }

  async remove(event) {
    const refId = event.currentTarget.dataset.refId
    const url   = `${this.deletePrefixValue}/${refId}`

    const resp = await this._fetch(url, "DELETE")
    if (!resp.ok) return

    this.listTarget.querySelector(`[data-deploy-key-id="${refId}"]`)?.remove()
    if (!this.listTarget.querySelector("[data-deploy-key-id]")) {
      this.emptyStateTarget?.classList.remove("hidden")
    }
  }

  async toggleEnabled(event) {
    const btn   = event.currentTarget
    const refId = btn.dataset.refId
    const url   = `${this.togglePrefixValue}/${refId}/toggle_enabled`

    const resp = await this._fetch(url, "PATCH")
    const data = await resp.json()
    if (!resp.ok) return

    // Update badge and button icon
    const row   = this.listTarget.querySelector(`[data-deploy-key-id="${refId}"]`)
    const badge = row?.querySelector("[data-badge]") || row?.querySelector("span.rounded-full")
    if (badge) {
      if (data.enabled) {
        badge.textContent = "Write enabled"
        badge.className = badge.className.replace("bg-gray-100 text-gray-500", "bg-green-100 text-green-700")
      } else {
        badge.textContent = "Read only"
        badge.className = badge.className.replace("bg-green-100 text-green-700", "bg-gray-100 text-gray-500")
      }
    }
    btn.dataset.enabled = String(data.enabled)
  }

  _insertItem(item) {
    const enabledClass  = item.enabled ? "bg-green-100 text-green-700" : "bg-gray-100 text-gray-500"
    const enabledLabel  = item.enabled ? "Write enabled" : "Read only"
    const lockIcon      = item.enabled ? "ri-lock-line" : "ri-lock-unlock-line"

    // Ensure list container exists
    let container = this.listTarget.querySelector(".border.border-gray-200.rounded-lg")
    if (!container) {
      container = document.createElement("div")
      container.className = "border border-gray-200 rounded-lg overflow-hidden"
      this.listTarget.prepend(container)
    }

    const hasSiblings = container.children.length > 0
    const row = document.createElement("div")
    row.className = `flex items-start justify-between px-5 py-4 ${hasSiblings ? "border-t border-gray-100" : ""} bg-white`
    row.dataset.deployKeyId = item.id
    row.innerHTML = `
      <div class="flex-1 min-w-0 mr-4">
        <div class="flex items-center gap-2 mb-1">
          <i class="ri-key-line text-sm text-gray-400 flex-shrink-0"></i>
          <span class="text-sm font-semibold text-gray-900">${this._esc(item.title)}</span>
          <span class="text-xs px-1.5 py-0.5 rounded-full font-medium ${enabledClass}">
            ${enabledLabel}
          </span>
        </div>
        <code class="text-xs text-gray-500 break-all">${this._esc(item.fingerprint)}</code>
        <p class="text-xs text-gray-400 mt-0.5">Added: <time datetime="${this._esc(item.created_at)}" data-controller="local-time" data-local-time-format-value="date">${this._esc(item.created_at)}</time></p>
      </div>
      <div class="flex items-center gap-2 flex-shrink-0">
        <button type="button"
                data-action="click->deploy-keys#toggleEnabled"
                data-ref-id="${item.id}"
                data-enabled="${item.enabled}"
                class="text-xs text-gray-500 hover:text-sky-600 border border-gray-200 rounded px-2 py-1 transition-colors">
          <i class="${lockIcon} text-sm"></i>
        </button>
        <button type="button"
                data-action="click->deploy-keys#remove"
                data-ref-id="${item.id}"
                class="text-gray-400 hover:text-red-500 transition-colors">
          <i class="ri-delete-bin-line text-base"></i>
        </button>
      </div>
    `
    container.appendChild(row)
  }

  _hideEmptyState() {
    this.emptyStateTarget?.classList.add("hidden")
  }

  _showError(msg) {
    this.errorMsgTarget.textContent = msg
    this.errorMsgTarget.classList.remove("hidden")
  }

  _clearError() {
    this.errorMsgTarget.textContent = ""
    this.errorMsgTarget.classList.add("hidden")
  }

  async _fetch(url, method, body = null) {
    const opts = {
      method,
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      }
    }
    if (body) opts.body = body
    if (method === "DELETE" || method === "PATCH") {
      if (!body) {
        const f = new FormData()
        f.append("_method", method.toLowerCase())
        opts.body = f
        opts.method = "POST"
      }
    }
    return fetch(url, opts)
  }

  _esc(str) {
    return String(str).replace(/[&<>"']/g, c =>
      ({ "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;" }[c]))
  }
}
