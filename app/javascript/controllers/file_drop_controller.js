import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dropzone", "input", "list", "submitBtn"]
  static values  = { uploadUrl: String, csrfToken: String, retryLabel: String }

  connect() {
    // Track staged files: [{ file, id, status: 'uploading'|'done'|'error', error }]
    this._staged = []
    this.inputTarget.addEventListener("change", (e) => {
      this._enqueue(Array.from(e.target.files))
      // Reset input so the same file can be re-selected after removal
      e.target.value = ""
    })
  }

  triggerPicker() { this.inputTarget.click() }

  onDragOver(e) {
    e.preventDefault()
    this.dropzoneTarget.classList.add("border-blue-400", "bg-blue-50")
  }

  onDragLeave() {
    this.dropzoneTarget.classList.remove("border-blue-400", "bg-blue-50")
  }

  onDrop(e) {
    e.preventDefault()
    this.dropzoneTarget.classList.remove("border-blue-400", "bg-blue-50")
    const files = Array.from(e.dataTransfer?.files || [])
    if (files.length) this._enqueue(files)
  }

  removeFile(e) {
    const idx = parseInt(e.currentTarget.dataset.idx, 10)
    this._staged.splice(idx, 1)
    this._render()
  }

  retryFile(e) {
    const idx = parseInt(e.currentTarget.dataset.idx, 10)
    const entry = this._staged[idx]
    if (!entry) return
    entry.status = 'uploading'
    entry.error  = null
    entry.id     = null
    this._render()
    this._uploadOne(idx)
  }

  // ── private ──────────────────────────────────────────────────────────────

  _enqueue(files) {
    const existingNames = new Set(this._staged.map(e => e.file.name))
    files
      .filter(f => !existingNames.has(f.name))
      .forEach(f => this._staged.push({ file: f, id: null, status: 'uploading', error: null }))
    this._render()
    // Kick off uploads for newly added entries
    this._staged.forEach((entry, idx) => {
      if (entry.status === 'uploading' && !entry._uploading) this._uploadOne(idx)
    })
  }

  async _uploadOne(idx) {
    const entry = this._staged[idx]
    if (!entry) return
    entry._uploading = true

    const fd = new FormData()
    fd.append("file", entry.file)

    try {
      const resp = await fetch(this.uploadUrlValue, {
        method:  "POST",
        headers: { "X-CSRF-Token": this.csrfTokenValue, "Accept": "application/json" },
        body:    fd
      })
      const data = await resp.json()
      if (!resp.ok) throw new Error(data.error || `Upload failed (${resp.status})`)

      entry.id     = data.id
      entry.status = 'done'
    } catch (err) {
      entry.status = 'error'
      entry.error  = err.message
    } finally {
      entry._uploading = false
      this._render()
    }
  }

  _render() {
    this.listTarget.innerHTML = ""

    this._staged.forEach((entry, idx) => {
      const row = document.createElement("div")
      row.className = "flex items-center gap-2 px-4 py-2.5 text-sm"

      const icon  = entry.status === 'error'
                      ? `<i class="ri-error-warning-line text-red-400 flex-shrink-0"></i>`
                      : entry.status === 'uploading'
                        ? `<i class="ri-loader-4-line text-gray-400 flex-shrink-0 animate-spin"></i>`
                        : `<i class="ri-attachment-2 text-gray-400 flex-shrink-0"></i>`

      const name  = `<span class="flex-1 truncate ${entry.status === 'error' ? 'text-red-600' : 'text-gray-700'}">${this._escape(entry.file.name)}</span>`
      const size  = `<span class="text-xs text-gray-400 flex-shrink-0">${this._humanSize(entry.file.size)}</span>`

      const retry = entry.status === 'error'
                      ? `<button type="button" data-action="click->file-drop#retryFile" data-idx="${idx}"
                                 class="text-xs text-blue-500 hover:underline flex-shrink-0">${this._t('retry')}</button>`
                      : ''

      const remove = `<button type="button" data-action="click->file-drop#removeFile" data-idx="${idx}"
                               class="text-gray-400 hover:text-red-500 flex-shrink-0 ml-1">
                        <i class="ri-close-line text-sm"></i>
                      </button>`

      // Hidden input carrying the attach_file id (only when upload succeeded)
      const hidden = entry.status === 'done' && entry.id
                       ? `<input type="hidden" name="attach_file_ids[]" value="${entry.id}">`
                       : ''

      row.innerHTML = `${icon}${name}${size}${retry}${remove}${hidden}`
      this.listTarget.appendChild(row)
    })

    // Disable submit while any file is still uploading
    if (this.hasSubmitBtnTarget) {
      const uploading = this._staged.some(e => e.status === 'uploading')
      this.submitBtnTarget.disabled = uploading
    }
  }

  _humanSize(bytes) {
    if (!bytes) return ""
    const units = ["B", "KB", "MB", "GB"]
    let i = 0, v = bytes
    while (v >= 1024 && i < units.length - 1) { v /= 1024; i++ }
    return `${v.toFixed(i === 0 ? 0 : 1)} ${units[i]}`
  }

  _escape(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  }

  _t(key) {
    if (key === 'retry') return this.retryLabelValue || 'Retry'
    return key
  }
}
