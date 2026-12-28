import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dropzone", "list", "input"]
  static values = {
    uploadUrl: String,
    csrfToken: String,
    fieldName: { type: String, default: "attach_id_array[]" },
    accept: String,
    multiple: { type: Boolean, default: true },
  }

  connect() {
    this.dropzoneTarget.addEventListener("dragover", this._onDragOver.bind(this))
    this.dropzoneTarget.addEventListener("dragleave", this._onDragLeave.bind(this))
    this.dropzoneTarget.addEventListener("drop", this._onDrop.bind(this))
  }

  triggerFilePicker() {
    const input = document.createElement("input")
    input.type = "file"
    input.multiple = this.multipleValue
    if (this.acceptValue) input.accept = this.acceptValue
    input.onchange = (e) => this._uploadFiles(Array.from(e.target.files))
    input.click()
  }

  removeFile(event) {
    const item = event.currentTarget.closest("[data-attach-id]")
    if (!item) return
    const id = item.dataset.attachId
    this._removeHiddenInput(id)
    item.remove()
  }

  _onDragOver(e) {
    e.preventDefault()
    this.dropzoneTarget.classList.add("border-blue-400", "bg-blue-50")
  }

  _onDragLeave() {
    this.dropzoneTarget.classList.remove("border-blue-400", "bg-blue-50")
  }

  _onDrop(e) {
    e.preventDefault()
    this.dropzoneTarget.classList.remove("border-blue-400", "bg-blue-50")
    const files = Array.from(e.dataTransfer.files)
    this._uploadFiles(files)
  }

  async _uploadFiles(files) {
    for (const file of files) {
      await this._uploadOne(file)
    }
  }

  async _uploadOne(file) {
    const itemEl = this._addPendingItem(file.name)

    const formData = new FormData()
    formData.append("file", file)

    try {
      const resp = await fetch(this.uploadUrlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": this.csrfTokenValue,
          Accept: "application/json",
        },
        body: formData,
      })

      if (!resp.ok) {
        const err = await resp.json().catch(() => ({}))
        throw new Error(err.message || `Upload failed (${resp.status})`)
      }

      const data = await resp.json()
      itemEl.dataset.attachId = data.id
      itemEl.querySelector("[data-status]").textContent = this._humanSize(data.size)
      this._addHiddenInput(data.id)
    } catch (err) {
      itemEl.querySelector("[data-status]").textContent = err.message
      itemEl.classList.add("text-red-600")
    }
  }

  _addPendingItem(name) {
    const el = document.createElement("div")
    el.className = "flex items-center gap-2 text-sm py-1.5 border-b border-gray-100 last:border-0"
    el.dataset.attachId = ""
    el.innerHTML = `
      <i class="ri-attachment-2 text-gray-400 flex-shrink-0"></i>
      <span class="flex-1 truncate text-gray-700">${this._escapeHtml(name)}</span>
      <span data-status class="text-gray-400 text-xs flex-shrink-0">…</span>
      <button type="button" data-action="click->uploader#removeFile"
              class="text-gray-400 hover:text-red-500 flex-shrink-0">
        <i class="ri-close-line text-sm"></i>
      </button>
    `
    this.listTarget.appendChild(el)
    return el
  }

  _addHiddenInput(id) {
    const inp = document.createElement("input")
    inp.type = "hidden"
    inp.name = this.fieldNameValue
    inp.value = id
    inp.dataset.attachHiddenId = id
    this.element.appendChild(inp)
  }

  _removeHiddenInput(id) {
    const inp = this.element.querySelector(`[data-attach-hidden-id="${id}"]`)
    if (inp) inp.remove()
  }

  _humanSize(bytes) {
    if (!bytes) return ""
    const units = ["B", "KB", "MB", "GB"]
    let i = 0,
      v = bytes
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024
      i++
    }
    return `${v.toFixed(i === 0 ? 0 : 1)} ${units[i]}`
  }

  _escapeHtml(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  }
}
