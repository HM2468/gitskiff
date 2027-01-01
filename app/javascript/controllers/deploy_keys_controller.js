import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["titleInput", "keyInput", "enabledInput", "errorMsg", "list", "emptyState"]
  static values = {
    createUrl: String,
    deletePrefix: String,
    togglePrefix: String,
    requiredMessage: String,
    addFailedMessage: String,
    enabledLabel: String,
    readOnlyLabel: String,
    addedAtLabel: String,
    switchToReadOnlyLabel: String,
    enableWriteAccessLabel: String,
    removeKeyLabel: String,
  }

  async add() {
    this._clearError()
    const title = this.titleInputTarget.value.trim()
    const key = this.keyInputTarget.value.trim()
    const enabled = this.enabledInputTarget.checked

    if (!title || !key) {
      this._showError(this.requiredMessageValue)
      return
    }

    const body = new FormData()
    body.append("deploy_key[title]", title)
    body.append("deploy_key[key]", key)
    body.append("deploy_key[enabled]", enabled ? "1" : "0")

    const resp = await this._fetch(this.createUrlValue, "POST", body)
    const data = await resp.json()

    if (!resp.ok) {
      this._showError(data.error || this.addFailedMessageValue)
      return
    }

    this._insertItem(data.item)
    this.titleInputTarget.value = ""
    this.keyInputTarget.value = ""
    this.enabledInputTarget.checked = false
    // Form and list are mutually exclusive — close the form to reveal the
    // list. close() re-shows every placeholder including the empty state,
    // so hide that afterwards.
    this.application.getControllerForElementAndIdentifier(this.element, "collapse")?.close()
    this._hideEmptyState()
  }

  async remove(event) {
    const refId = event.currentTarget.dataset.refId
    const url = `${this.deletePrefixValue}/${refId}`

    const resp = await this._fetch(url, "DELETE")
    if (!resp.ok) return

    this.listTarget.querySelector(`[data-deploy-key-id="${refId}"]`)?.remove()
    if (!this.listTarget.querySelector("[data-deploy-key-id]")) {
      this.emptyStateTarget?.classList.remove("hidden")
    }
  }

  async toggleEnabled(event) {
    const btn = event.currentTarget
    const refId = btn.dataset.refId
    const url = `${this.togglePrefixValue}/${refId}/toggle_enabled`

    const resp = await this._fetch(url, "PATCH")
    const data = await resp.json()
    if (!resp.ok) return

    // Update badge and button icon
    const row = this.listTarget.querySelector(`[data-deploy-key-id="${refId}"]`)
    const badge = row?.querySelector("[data-badge]") || row?.querySelector("span.rounded-full")
    if (badge) {
      if (data.enabled) {
        badge.textContent = this.enabledLabelValue
        badge.className = badge.className.replace("bg-theme-300 text-gray-600", "bg-success-bg text-success")
      } else {
        badge.textContent = this.readOnlyLabelValue
        badge.className = badge.className.replace("bg-success-bg text-success", "bg-theme-300 text-gray-600")
      }
    }
    btn.dataset.enabled = String(data.enabled)
  }

  _insertItem(item) {
    const enabledClass = item.enabled ? "bg-success-bg text-success" : "bg-theme-300 text-gray-600"
    const enabledLabel = item.enabled ? this.enabledLabelValue : this.readOnlyLabelValue
    const lockIcon = item.enabled ? "ri-lock-line" : "ri-lock-unlock-line"
    const addedAtLabel = this.addedAtLabelValue

    // Ensure list container exists
    let container = this.listTarget.querySelector(".border.border-theme-400.rounded-lg")
    if (!container) {
      container = document.createElement("div")
      container.className = "border border-theme-400 rounded-lg overflow-hidden"
      this.listTarget.prepend(container)
    }

    const hasSiblings = container.children.length > 0
    const row = document.createElement("div")
    row.className = `flex items-start justify-between px-5 py-4 ${hasSiblings ? "border-t border-theme-400" : ""} bg-theme-100`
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
        <p class="text-xs text-gray-400 mt-0.5">${this._esc(addedAtLabel)}: <time datetime="${this._esc(item.created_at)}" data-controller="local-time" data-local-time-format-value="date">${this._esc(item.created_at)}</time></p>
      </div>
      <div class="flex items-center gap-2 flex-shrink-0">
        <button type="button"
                data-action="click->deploy-keys#toggleEnabled"
                data-ref-id="${item.id}"
                data-enabled="${item.enabled}"
                class="btn-icon btn-icon-sm btn-icon-outline"
                title="${this._esc(item.enabled ? this.switchToReadOnlyLabelValue : this.enableWriteAccessLabelValue)}"
                aria-label="${this._esc(item.enabled ? this.switchToReadOnlyLabelValue : this.enableWriteAccessLabelValue)}">
          <i class="${lockIcon}"></i>
        </button>
        <button type="button"
                data-action="click->deploy-keys#remove"
                data-ref-id="${item.id}"
                class="btn-icon btn-icon-sm btn-icon-ghost btn-icon-hover-danger"
                title="${this._esc(this.removeKeyLabelValue)}"
                aria-label="${this._esc(this.removeKeyLabelValue)}">
          <i class="ri-delete-bin-line"></i>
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
        Accept: "application/json",
      },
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
    return String(str).replace(
      /[&<>"']/g,
      (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]
    )
  }
}
