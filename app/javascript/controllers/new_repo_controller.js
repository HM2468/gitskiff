import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "pathInput", "namespacePath",
    "visibilityInput", "visibilityLabel",
    "gitignoreInput", "gitignoreLabel",
    "descInput", "descCount"
  ]

  // Sync repo name → path field (auto-slugify while user types)
  syncName(e) {
    const slug = e.target.value
      .toLowerCase()
      .replace(/\s+/g, "-")
      .replace(/[^a-z0-9._-]/g, "")
    this.pathInputTarget.value = slug
  }

  // Select owner namespace from dropdown
  selectNamespace(e) {
    const btn = e.currentTarget
    this.namespacePathTarget.value = btn.dataset.namespacePath
  }

  // Select visibility
  selectVisibility(e) {
    const value = e.currentTarget.dataset.value
    this.visibilityInputTarget.value = value
    this.visibilityLabelTarget.textContent = e.currentTarget.firstChild.textContent.trim()
  }

  // Select .gitignore template
  selectGitignore(e) {
    const value = e.currentTarget.dataset.value
    this.gitignoreInputTarget.value = value
    this.gitignoreLabelTarget.textContent = value || e.currentTarget.textContent.trim()
  }

  // Description character counter
  countDesc() {
    const len = this.descInputTarget.value.length
    this.descCountTarget.textContent = this.descCountTarget.textContent.replace(/^\d+/, len)
  }

}
