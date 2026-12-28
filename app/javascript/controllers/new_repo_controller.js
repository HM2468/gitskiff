import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "nameInput",
    "pathInput",
    "namespacePath",
    "pathFeedback",
    "namespaceAvatar",
    "namespaceLabel",
    "visibilityInput",
    "visibilityLabel",
    "gitignoreInput",
    "gitignoreLabel",
    "gitignoreSearch",
    "gitignoreList",
    "gitignoreItem",
    "visibilityItem",
    "descInput",
    "descCount",
  ]
  static values = { checkPathUrl: String, openSourceNamespaces: Array }

  #debounceTimer = null

  connect() {
    this.#syncVisibilityOptions()
  }

  // Sync repo name → path field until the path is manually edited.
  syncPath(e) {
    if (this.pathInputTarget.dataset.touched === "true") return

    this.pathInputTarget.value = this.#slug(e.target.value)
    this.debouncedCheckPath()
  }

  markPathTouched() {
    this.pathInputTarget.dataset.touched = "true"
  }

  debouncedCheckPath() {
    clearTimeout(this.#debounceTimer)
    this.#debounceTimer = setTimeout(() => this.#checkPath(), 400)
  }

  async #checkPath() {
    const path = this.pathInputTarget.value.trim()
    const namespacePath = this.namespacePathTarget.value.trim()
    const feedback = this.pathFeedbackTarget

    if (!path) {
      feedback.textContent = ""
      return
    }

    const url = new URL(this.checkPathUrlValue, window.location.origin)
    url.searchParams.set("namespace_path", namespacePath)
    url.searchParams.set("path", path)

    try {
      const res = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await res.json()
      feedback.textContent = data.message
      feedback.className = `text-xs mt-1 ${data.available ? "text-green-700" : "text-red-700"}`
    } catch {
      feedback.textContent = ""
    }
  }

  // Select owner namespace from dropdown
  selectNamespace(e) {
    const btn = e.currentTarget
    this.namespacePathTarget.value = btn.dataset.namespacePath
    if (this.hasNamespaceLabelTarget) {
      this.namespaceLabelTarget.textContent = btn.dataset.namespaceName
      this.namespaceLabelTarget.title = btn.dataset.namespaceName
    }
    if (this.hasNamespaceAvatarTarget) {
      const avatar = btn.querySelector("[data-namespace-avatar]")
      if (avatar) this.namespaceAvatarTarget.innerHTML = avatar.innerHTML
    }
    clearTimeout(this.#debounceTimer)
    this.#checkPath()
    this.#syncVisibilityOptions()
    this.#hideDropdown(btn)
  }

  // Select visibility
  selectVisibility(e) {
    this.#applyVisibility(e.currentTarget)
  }

  #applyVisibility(item) {
    const value = item.dataset.value
    this.visibilityInputTarget.value = value
    this.visibilityLabelTarget.textContent =
      item.querySelector("[data-visibility-label]")?.textContent.trim() || item.dataset.label || value

    item.parentElement.querySelectorAll(".dropdown-item").forEach((el) => {
      const selected = el === item
      el.classList.toggle("selected", selected)
      el.querySelector(".check-icon")?.classList.toggle("invisible", !selected)
    })
    this.#hideDropdown(item)
  }

  // The public option is offered only under an owner that allows it
  // (openSourceNamespaces: the personal namespace, a team with Repo Admin
  // and above); a public choice under another owner falls back to private
  #syncVisibilityOptions() {
    const allowed = this.openSourceNamespacesValue.includes(this.namespacePathTarget.value.trim())
    const publicItem = this.visibilityItemTargets.find((item) => item.dataset.value === "public")
    if (publicItem) publicItem.classList.toggle("hidden", !allowed)

    if (!allowed && this.visibilityInputTarget.value === "public") {
      const privateItem = this.visibilityItemTargets.find((item) => item.dataset.value === "private")
      if (privateItem) this.#applyVisibility(privateItem)
    }
  }

  // Select .gitignore template
  selectGitignore(e) {
    const value = e.currentTarget.dataset.value
    this.gitignoreInputTarget.value = value
    this.gitignoreLabelTarget.textContent = value || e.currentTarget.textContent.trim()
    if (this.hasGitignoreSearchTarget) {
      // The next opening lists every template again: the box is emptied
      // without searching (search-box:reset, search_box_controller) and the
      // filter is dropped with it
      this.gitignoreSearchTarget.dispatchEvent(new CustomEvent("search-box:reset", { bubbles: true }))
      this._gitignoreQuery = ""
      this.filterGitignore()
    }
    this.#hideDropdown(e.currentTarget)
  }

  // search-box:search — the menu's search box (the shared one,
  // search_box_controller) announced a query after its pause
  filterGitignore(event) {
    if (event) this._gitignoreQuery = event.detail.query.toLowerCase()
    const query = this._gitignoreQuery || ""
    this.gitignoreItemTargets.forEach((item) => {
      const name = item.dataset.gitignoreName || item.textContent.trim().toLowerCase()
      item.classList.toggle("hidden", query && !name.includes(query))
    })

    if (this.hasGitignoreListTarget) {
      this.gitignoreListTarget.scrollTop = 0
    }
  }

  // Description character counter
  countDesc() {
    const len = this.descInputTarget.value.length
    this.descCountTarget.textContent = this.descCountTarget.textContent.replace(/^\d+/, len)
  }

  #hideDropdown(item) {
    item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
  }

  #slug(value) {
    return value
      .toLowerCase()
      .replace(/\s+/g, "-")
      .replace(/[^a-z0-9._-]/g, "")
  }

  // The form is opened in a new tab, so cancel closes it. Browsers only allow
  // closing tabs that were not navigated into; fall back to the link href.
  cancel(e) {
    e.preventDefault()
    const fallback = e.currentTarget.href
    window.close()
    setTimeout(() => {
      if (!window.closed) window.location.href = fallback
    }, 100)
  }
}
