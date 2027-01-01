import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

export default class extends Controller {
  static targets = ["branchSelect", "pathInput", "errorMsg", "list", "emptyState"]
  static values = {
    createUrl: String,
    deleteUrlPrefix: String,
    saveSuccess: String,
    deleteSuccess: String,
    deleteConfirmTitle: String,
    deleteConfirmMessageTemplate: String,
    confirmLabel: String,
    cancelLabel: String,
    errorRequired: String,
    addFailedMessage: String,
    networkErrorMessage: String,
  }

  async add(event) {
    const branch = this.branchSelectTarget.value.trim()
    const path = this.pathInputTarget.value.trim()

    // Blur fires whenever the field loses focus, including when the user
    // leaves it empty (e.g. clicking around the panel) — don't nag them
    // with a validation error in that case, only on an explicit Enter.
    const isSilentBlur = event?.type === "blur"

    this._clearError()

    if (!branch || !path) {
      if (!isSilentBlur) {
        this._showError(this.errorRequiredValue)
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
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json()

      if (!resp.ok) {
        this._showError(data.error || this.addFailedMessageValue)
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
      showFlash("notice", this.saveSuccessValue)
    } catch {
      this._showError(this.networkErrorMessageValue)
    }
  }

  async remove(event) {
    const btn = event.currentTarget
    const itemId = btn.dataset.itemId
    const url = `${this.deleteUrlPrefixValue}/${itemId}`

    const body = new FormData()
    body.append("_method", "delete")

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      if (!resp.ok) return

      const row = this.listTarget.querySelector(`[data-readonly-item-id="${itemId}"]`)
      const group = row?.closest("[data-branch-group]")
      row?.remove()
      if (group) this._updateBranchCount(group)
      this._cleanupEmptyBranchGroups()
      showFlash("notice", this.deleteSuccessValue)
    } catch {
      // silent
    }
  }

  _insertItem(item) {
    // Find or create branch group
    let group = this.listTarget.querySelector(`[data-branch-group="${item.branch}"]`)

    if (!group) {
      group = document.createElement("div")
      group.className = "mb-4"
      group.dataset.branchGroup = item.branch
      group.innerHTML = `
        <div class="flex items-center gap-2 mb-2">
          <i class="ri-git-branch-line text-sm text-gray-400"></i>
          <span class="text-sm font-semibold text-gray-700">${this._escapeHtml(item.branch)}</span>
          <span class="text-xs text-gray-400" data-branch-count>(1)</span>
        </div>
        <div class="border border-theme-400 rounded-lg overflow-hidden" data-branch-items></div>
      `
      this.listTarget.prepend(group)
    }

    const container = group.querySelector("[data-branch-items]")
    const isDir = item.path.endsWith("/")
    const icon = isDir
      ? `<i class="ri-folder-line repo-folder-icon text-sm"></i>`
      : `<i class="ri-file-line text-sm text-gray-400"></i>`

    const row = document.createElement("div")
    row.className =
      "flex items-center justify-between px-4 py-3" +
      (container.children.length > 0 ? " border-t border-theme-400" : "")
    row.dataset.readonlyItemId = item.id
    const confirmMessage = this.deleteConfirmMessageTemplateValue.replace("__PATH__", this._escapeHtml(item.path))
    row.innerHTML = `
      <div class="flex items-center gap-2">
        ${icon}
        <code class="text-sm text-gray-800">${this._escapeHtml(item.path)}</code>
      </div>
      <div data-controller="modal">
        <button type="button"
                data-action="click->modal#open"
                class="text-gray-400 hover:text-danger transition-colors">
          <i class="ri-delete-bin-line text-base"></i>
        </button>
        <dialog data-modal-target="dialog"
                data-action="click->modal#backdropClose"
                class="m-auto rounded-2xl shadow-xl border border-theme-400 p-0 w-full max-w-sm text-left backdrop:bg-black/40">
          <div class="px-6 pt-6 pb-2">
            <h3 class="text-base font-semibold text-gray-900 mb-3">${this._escapeHtml(this.deleteConfirmTitleValue)}</h3>
            <p class="text-sm text-gray-700">${confirmMessage}</p>
          </div>
          <div class="px-6 py-4 flex justify-end gap-3">
            <button type="button" class="btn btn-secondary btn-sm" data-action="click->modal#close">
              ${this._escapeHtml(this.cancelLabelValue)}
            </button>
            <button type="button" class="btn btn-primary btn-sm"
                    data-action="click->readonly-files#remove click->modal#close"
                    data-item-id="${item.id}">
              ${this._escapeHtml(this.confirmLabelValue)}
            </button>
          </div>
        </dialog>
      </div>
    `
    container.appendChild(row)

    // Update count badge
    this._updateBranchCount(group)
  }

  _updateBranchCount(group) {
    const countEl = group.querySelector("[data-branch-count]")
    const count = group.querySelectorAll("[data-readonly-item-id]").length
    if (countEl) countEl.textContent = `(${count})`
  }

  _cleanupEmptyBranchGroups() {
    this.listTarget.querySelectorAll("[data-branch-group]").forEach((group) => {
      const container = group.querySelector("[data-branch-items]")
      if (container && container.children.length === 0) group.remove()
    })

    const hasItems = this.listTarget.querySelector("[data-readonly-item-id]")
    if (!hasItems && this.hasEmptyStateTarget) {
      this.emptyStateTarget.classList.remove("hidden")
    }
  }

  _hideEmptyState() {
    if (this.hasEmptyStateTarget) this.emptyStateTarget.classList.add("hidden")
  }

  _showError(msg) {
    if (this.hasErrorMsgTarget) {
      this.errorMsgTarget.textContent = msg
      this.errorMsgTarget.classList.remove("hidden")
    }
  }

  _clearError() {
    if (this.hasErrorMsgTarget) {
      this.errorMsgTarget.textContent = ""
      this.errorMsgTarget.classList.add("hidden")
    }
  }

  _escapeHtml(str) {
    return str.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c])
  }
}
