// Swaps the clone URL protocol (HTTPS / SSH) across the empty-repository
// quick-setup block. The server renders the HTTPS variant, so the page works
// without JS; the buttons only rewrite the URL text in place.
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "url", "httpsTab", "sshTab", "httpsHint", "sshHint" ]
  static values = { httpsUrl: String, sshUrl: String }

  selectHttps() {
    this._apply(this.httpsUrlValue, this.httpsTabTarget, this.sshTabTarget)
  }

  selectSsh() {
    this._apply(this.sshUrlValue, this.sshTabTarget, this.httpsTabTarget)
  }

  // CSS follows aria-pressed to keep the visual and accessible state aligned.
  _apply(url, activeTab, inactiveTab) {
    this.urlTargets.forEach(node => {
      node.textContent = url
      // Keep the truncation tooltip (if any) in sync with the swapped URL.
      if (node.hasAttribute("title")) node.setAttribute("title", url)
    })
    activeTab.setAttribute("aria-pressed", "true")
    inactiveTab.setAttribute("aria-pressed", "false")
    const https = activeTab === this.httpsTabTarget
    this.httpsHintTarget.hidden = !https
    this.sshHintTarget.hidden = https
  }
}
