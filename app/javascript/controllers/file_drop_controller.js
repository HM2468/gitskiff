import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dropzone", "input", "list"]
  static values  = { formId: String }

  connect() {
    this.inputTarget.addEventListener("change", (e) => {
      this._renderFiles(Array.from(e.target.files))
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

    const dt = e.dataTransfer
    if (!dt?.files?.length) return

    // Assign dropped files to the hidden input via DataTransfer
    const transfer = new DataTransfer()
    const existing = this.inputTarget.files ? Array.from(this.inputTarget.files) : []
    ;[...existing, ...Array.from(dt.files)].forEach(f => transfer.items.add(f))
    this.inputTarget.files = transfer.files

    this._renderFiles(Array.from(this.inputTarget.files))
  }

  _renderFiles(files) {
    this.listTarget.innerHTML = ""
    files.forEach(file => {
      const row = document.createElement("div")
      row.className = "flex items-center gap-2 px-4 py-2.5 text-sm"
      row.innerHTML = `
        <i class="ri-attachment-2 text-gray-400 flex-shrink-0"></i>
        <span class="flex-1 truncate text-gray-700">${this._escape(file.name)}</span>
        <span class="text-xs text-gray-400 flex-shrink-0">${this._humanSize(file.size)}</span>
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
