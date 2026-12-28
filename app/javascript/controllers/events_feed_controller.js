import { Controller } from "@hotwired/stimulus"

// "Load more" paging of an events/list feed — the profile activity pattern
// (user_profile_controller.js): the page renders the first batch, the button
// fetches every following batch as the rendered partial, with the id of the
// last event shown as the prev_id cursor, and inserts it above itself. The
// next cursor and the has-more flag travel in the X-Events-* headers; an
// empty batch (204) ends the feed.
export default class extends Controller {
  static targets = ["button"]
  static values = { url: String, prevId: String }

  loadMore() {
    if (!this.prevIdValue || this.loading) return
    this.loading = true
    const button = this.buttonTarget
    button.disabled = true

    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("prev_id", this.prevIdValue)

    fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      .then((response) => {
        this.prevIdValue = response.headers.get("X-Events-Prev-Id") || ""
        return response.text().then((html) => ({
          html,
          hasMore: response.headers.get("X-Events-Has-More") === "true",
        }))
      })
      .then(({ html, hasMore }) => {
        // Insert first: the button is the anchor
        if (html.trim()) button.insertAdjacentHTML("beforebegin", html)
        if (hasMore) button.disabled = false
        else button.remove()
        this.loading = false
      })
      .catch(() => {
        button.disabled = false
        this.loading = false
      })
  }
}
