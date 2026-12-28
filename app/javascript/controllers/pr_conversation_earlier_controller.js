import { Controller } from "@hotwired/stimulus"

// "Load N earlier" affordance above the PR conversation timeline — mirrors
// the load-more pattern in user_profile_controller.js (X-Conversation-* headers
// instead of a JSON body, since the response is a rendered HTML partial).
export default class extends Controller {
  static targets = ["button", "items"]
  static values = { url: String }

  load() {
    const beforeId = this.buttonTarget.dataset.prConversationEarlierBeforeIdValue
    if (!beforeId) return

    this.buttonTarget.disabled = true
    this.buttonTarget.classList.add("opacity-50", "pointer-events-none")

    fetch(`${this.urlValue}?before_id=${beforeId}`, {
      headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" },
    })
      .then((r) => {
        const olderCount = parseInt(r.headers.get("X-Conversation-Older-Count") || "0", 10)
        const nextBeforeId = r.headers.get("X-Conversation-Next-Before-Id")

        if (olderCount > 0 && nextBeforeId) {
          this.buttonTarget.dataset.prConversationEarlierBeforeIdValue = nextBeforeId
          this.buttonTarget.disabled = false
          this.buttonTarget.classList.remove("opacity-50", "pointer-events-none")
        } else {
          this.buttonTarget.remove()
        }

        return r.text()
      })
      .then((html) => {
        this.itemsTarget.insertAdjacentHTML("afterbegin", html)
      })
      .catch(() => {
        this.buttonTarget.disabled = false
        this.buttonTarget.classList.remove("opacity-50", "pointer-events-none")
      })
  }
}
