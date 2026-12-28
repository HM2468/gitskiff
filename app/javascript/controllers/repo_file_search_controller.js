import { Controller } from "@hotwired/stimulus"

// "Go to file" box at the top of the repository file tree (repos/_file_search):
// searches the files of the shown ref as the user types and lists the
// matches under the box (arrow keys + Enter pick one); a match opens with a
// full navigation — a directory at its tree, a file at its blob. The "t" key
// focuses the box anywhere outside an input. Its own controller so the box
// stays a self-contained piece of the tree (repo-sidebar manages the folder
// rows). The box itself is the shared one (search_box_controller): it
// debounces the typing, announces each query as `search-box:search`, clears
// itself on Escape (the empty query closes the results) and announces an
// Escape in the empty box as `search-box:escape`.
export default class extends Controller {
  static targets = ["input", "dropdown"]
  static values = { owner: String, repo: String, ref: String, url: String, i18nNoFiles: String }

  connect() {
    this._active = false
    this._selectedIdx = -1
    this._request = 0 // only the latest search may render

    this._boundDocClick = this._onDocClick.bind(this)
    this._boundDocKeydown = this._onDocKeydown.bind(this)
    document.addEventListener("click", this._boundDocClick)
    document.addEventListener("keydown", this._boundDocKeydown)
  }

  disconnect() {
    document.removeEventListener("click", this._boundDocClick)
    document.removeEventListener("keydown", this._boundDocKeydown)
  }

  // search-box:search — an empty query closes the results
  search(event) {
    const q = event.detail.query
    if (!q) return this._closeDropdown()
    this._runSearch(q)
  }

  keydown(event) {
    if (!this._active) return
    const items = this.dropdownTarget.querySelectorAll("[data-file-result]")
    if (!items.length) return

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this._selectedIdx = Math.min(this._selectedIdx + 1, items.length - 1)
      this._highlightResult(items)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      this._selectedIdx = Math.max(this._selectedIdx - 1, 0)
      this._highlightResult(items)
    } else if (event.key === "Enter") {
      event.preventDefault()
      if (this._selectedIdx >= 0 && items[this._selectedIdx]) {
        items[this._selectedIdx].click()
      }
    }
  }

  // search-box:escape — Escape in an empty box leaves it
  escape() {
    this._closeDropdown()
    this.inputTarget.blur()
  }

  async _runSearch(query) {
    if (!this.hasUrlValue) return
    const request = ++this._request
    const url = `${this.urlValue}?ref=${encodeURIComponent(this.refValue)}&q=${encodeURIComponent(query)}`
    try {
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) return
      const data = await resp.json()
      if (request !== this._request) return
      this._renderSearchResults(data.files || [], query)
    } catch (e) {
      /* ignore */
    }
  }

  _renderSearchResults(files, query) {
    const dropdown = this.dropdownTarget
    this._selectedIdx = -1

    if (!files.length) {
      dropdown.innerHTML = `<div class="px-4 py-3 text-sm text-gray-400">${this._esc(this.i18nNoFilesValue)}</div>`
    } else {
      dropdown.innerHTML = files
        .map((file) => {
          const isTree = file.type === "tree"
          const path = file.path
          const parts = path.split("/")
          const name = parts[parts.length - 1]
          const dir = parts.slice(0, -1).join("/")

          // Highlight matched segments in dir and name separately
          const nameHl = this._highlight(name, query)
          const dirHl = dir ? `<span class="opacity-75">${this._highlight(dir, query)}/</span>` : ""
          const icon = isTree
            ? `<i class="ri-folder-fill repo-folder-icon flex-shrink-0 text-sm"></i>`
            : `<i class="ri-file-text-line dropdown-item-icon flex-shrink-0 text-sm"></i>`
          const href = this._esc(
            isTree ? `/${this.ownerValue}/${this.repoValue}/tree/${this.refValue}/${path}` : this._blobUrl(file)
          )

          return `<a href="${href}"
                   data-file-result
                   class="dropdown-item px-4 cursor-pointer">
                  ${icon}
                  <span class="truncate min-w-0">${dirHl}<span class="font-semibold">${nameHl}</span></span>
                </a>`
        })
        .join("")
    }

    dropdown.classList.remove("hidden")
    this._active = true
  }

  _highlight(text, query) {
    if (!query) return this._esc(text)
    const safeQ = query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    let html = ""
    let offset = 0
    for (const match of text.matchAll(new RegExp(safeQ, "gi"))) {
      html += this._esc(text.slice(offset, match.index))
      html += `<mark>${this._esc(match[0])}</mark>`
      offset = match.index + match[0].length
    }
    return html + this._esc(text.slice(offset))
  }

  _highlightResult(items) {
    items.forEach((el, i) => {
      el.classList.toggle("selected", i === this._selectedIdx)
    })
    if (this._selectedIdx >= 0) {
      items[this._selectedIdx].scrollIntoView({ block: "nearest" })
    }
  }

  // Also drops a search still in flight: its results must not reopen the list
  _closeDropdown() {
    this._request++
    if (this.hasDropdownTarget) {
      this.dropdownTarget.classList.add("hidden")
      this.dropdownTarget.innerHTML = ""
    }
    this._active = false
    this._selectedIdx = -1
  }

  _onDocClick(e) {
    if (!this._active) return
    if (this.element.contains(e.target)) return
    this._closeDropdown()
  }

  // "t" focuses the box when the user is not typing somewhere else
  _onDocKeydown(e) {
    if (e.key !== "t" && e.key !== "T") return
    const tag = document.activeElement?.tagName
    if (tag === "INPUT" || tag === "TEXTAREA" || document.activeElement?.isContentEditable) return
    e.preventDefault()
    if (this.hasInputTarget) {
      this.inputTarget.focus()
      this.inputTarget.select()
    }
  }

  _blobUrl(file) {
    const blobId = file.blob_id
    const filePath = file.raw_path || file.path || null
    const params = new URLSearchParams()
    params.set("ref", this.refValue)
    if (filePath) params.set("path", filePath)
    return `/${this.ownerValue}/${this.repoValue}/blob/${blobId}?${params}`
  }

  _esc(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
  }
}
