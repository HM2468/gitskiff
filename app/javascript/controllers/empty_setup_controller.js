// Swaps the clone URL protocol (HTTPS / SSH) across the empty-repository
// quick-setup block. The server renders the HTTPS variant, so the page works
// without JS; the buttons only rewrite the URL text in place.
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "url", "httpsTab", "sshTab" ]
  static values = { httpsUrl: String, sshUrl: String }

  selectHttps() {
    this._apply(this.httpsUrlValue, this.httpsTabTarget, this.sshTabTarget)
  }

  selectSsh() {
    this._apply(this.sshUrlValue, this.sshTabTarget, this.httpsTabTarget)
  }

  // The pressed button reads as selected: btn-secondary (bordered) over
  // btn-ghost (transparent), plus the aria-pressed state.
  _apply(url, activeTab, inactiveTab) {
    this.urlTargets.forEach(node => {
      node.textContent = url
      // Keep the truncation tooltip (if any) in sync with the swapped URL.
      if (node.hasAttribute("title")) node.setAttribute("title", url)
    })
    activeTab.classList.add("btn-secondary")
    activeTab.classList.remove("btn-ghost")
    activeTab.setAttribute("aria-pressed", "true")
    inactiveTab.classList.add("btn-ghost")
    inactiveTab.classList.remove("btn-secondary")
    inactiveTab.setAttribute("aria-pressed", "false")
  }
}
