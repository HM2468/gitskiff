import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["branchSelect", "pathInput", "errorMsg", "list", "emptyState"]
  static values  = { createUrl: String, deleteUrlPrefix: String }

  async add(event) {
    const branch = this.branchSelectTarget.value.trim()
    const path   = this.pathInputTarget.value.trim()

    // Blur fires whenever the field loses focus, including when the user
    // leaves it empty (e.g. clicking around the panel) — don't nag them
    // with a validation error in that case, only on an explicit Enter.
    const isSilentBlur = event?.type === "blur"

    this._clearError()

    if (!branch || !path) {
      if (!isSilentBlur) {
        this._showError(this.element.dataset.errorRequired || "Branch and path are required.")
      }
      return
    }

    const body = new FormData()
    body.append("branch", branch)
    body.append("path", path)
    body.append("_method", "post")

    try {
      const resp = await fetch(this.createUrlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json()

      if (!resp.ok) {
        this._showError(data.error || "Failed to add readonly path.")
        return
      }

      // Insert the new item into the list DOM
      this._insertItem(data.item)
      this.pathInputTarget.value = ""
      // Form and list are mutually exclusive — close the form so the list
      // (with the new item) becomes visible again. close() re-shows every
      // placeholder including the empty state, so hide that afterwards.
      this.application.getControllerForElementAndIdentifier(this.element, "collapse")?.close()
      this._hideEmptyState()
    } catch {
      this._showError("Network error. Please try again.")
    }
  }

  async remove(event) {
    const btn    = event.currentTarget
    const itemId = btn.dataset.itemId
    const url    = `${this.deleteUrlPrefixValue}/${itemId}`

    const body = new FormData()
    body.append("_method", "delete")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        },
        body
      })
      if (!resp.ok) return

      const row = this.listTarget.querySelector(`[data-readonly-item-id="${itemId}"]`)
      row?.remove()
      this._cleanupEmptyBranchGroups()
    } catch {
      // silent
    }
  }

  _insertItem(item) {
    // Find or create branch group
    let group = this.listTarget.querySelector(`[data-branch-group="${item.branch}"]`)

    if (!group) {
      group = document.createElement('div')
      group.className = 'mb-4'
      group.dataset.branchGroup = item.branch
      group.innerHTML = `
        <div class="flex items-center gap-2 mb-2">
          <span class="text-sm font-semibold text-gray-700">${this._escapeHtml(item.branch)}</span>
          <span class="text-xs text-gray-400" data-branch-count>(1)</span>
        </div>
        <div class="border border-gray-200 rounded-lg overflow-hidden" data-branch-items></div>
      `
      this.listTarget.prepend(group)
    }

    const container = group.querySelector('[data-branch-items]')
    const isDir = item.path.endsWith('/')
    const icon  = isDir
      ? `<i class="ri-folder-line text-sm text-amber-500"></i>`
      : `<i class="ri-file-line text-sm text-gray-400"></i>`

    const row = document.createElement('div')
    row.className = 'flex items-center justify-between px-4 py-3' + (container.children.length > 0 ? ' border-t border-gray-100' : '')
    row.dataset.readonlyItemId = item.id
    row.innerHTML = `
      <div class="flex items-center gap-2">
        ${icon}
        <code class="text-sm text-gray-800">${this._escapeHtml(item.path)}</code>
      </div>
      <button type="button"
              data-action="click->readonly-files#remove"
              data-item-id="${item.id}"
              class="text-gray-400 hover:text-red-500 transition-colors">
        <i class="ri-delete-bin-line text-base"></i>
      </button>
    `
    container.appendChild(row)

    // Update count badge
    const countEl = group.querySelector('[data-branch-count]')
    if (countEl) countEl.textContent = `(${container.children.length})`
  }

  _cleanupEmptyBranchGroups() {
    this.listTarget.querySelectorAll('[data-branch-group]').forEach(group => {
      const container = group.querySelector('[data-branch-items]')
      if (container && container.children.length === 0) group.remove()
    })

    const hasItems = this.listTarget.querySelector('[data-readonly-item-id]')
    if (!hasItems && this.hasEmptyStateTarget) {
      this.emptyStateTarget.classList.remove('hidden')
    }
  }

  _hideEmptyState() {
    if (this.hasEmptyStateTarget) this.emptyStateTarget.classList.add('hidden')
  }

  _showError(msg) {
    if (this.hasErrorMsgTarget) {
      this.errorMsgTarget.textContent = msg
      this.errorMsgTarget.classList.remove('hidden')
    }
  }

  _clearError() {
    if (this.hasErrorMsgTarget) {
      this.errorMsgTarget.textContent = ""
      this.errorMsgTarget.classList.add('hidden')
    }
  }

  _escapeHtml(str) {
    return str.replace(/[&<>"']/g, c => ({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' }[c]))
  }
}
