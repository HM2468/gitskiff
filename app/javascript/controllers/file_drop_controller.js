import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dropzone", "input", "list"]

  connect() {
    this._files = []
    this.inputTarget.addEventListener("change", (e) => {
      // e.target.files has only the newly selected files at this point;
      // this._files is the accumulated list from previous picks
      this._mergeFiles(Array.from(e.target.files))
    })
  }

  triggerPicker() {
    this.inputTarget.click()
  }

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
    if (files.length) this._mergeFiles(files)
  }

  removeFile(e) {
    const idx = parseInt(e.currentTarget.dataset.idx, 10)
    this._files.splice(idx, 1)
    this._syncInput()
    this._renderFiles()
  }

  _mergeFiles(incoming) {
    const existingNames = new Set(this._files.map(f => f.name))
    incoming.filter(f => !existingNames.has(f.name)).forEach(f => this._files.push(f))
    this._syncInput()
    this._renderFiles()
  }

  // Write accumulated files back to the input so the form submits them
  _syncInput() {
    const dt = new DataTransfer()
    this._files.forEach(f => dt.items.add(f))
    this.inputTarget.files = dt.files
  }

  _renderFiles() {
    this.listTarget.innerHTML = ""
    this._files.forEach((file, idx) => {
      const row = document.createElement("div")
      row.className = "flex items-center gap-2 px-4 py-2.5 text-sm"
      row.innerHTML = `
        <i class="ri-attachment-2 text-gray-400 flex-shrink-0"></i>
        <span class="flex-1 truncate text-gray-700">${this._escape(file.name)}</span>
        <span class="text-xs text-gray-400 flex-shrink-0">${this._humanSize(file.size)}</span>
        <button type="button"
                data-action="click->file-drop#removeFile"
                data-idx="${idx}"
                class="text-gray-400 hover:text-red-500 flex-shrink-0 ml-1">
          <i class="ri-close-line text-sm"></i>
        </button>
      `
      this.listTarget.appendChild(row)
    })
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
}
