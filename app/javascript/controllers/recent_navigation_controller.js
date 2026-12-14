import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["item", "empty"]

  filter(event) {
    const query = event.detail.query.trim().toLocaleLowerCase()
    let visible = 0

    for (const item of this.itemTargets) {
      const matches = item.dataset.search.toLocaleLowerCase().includes(query)
      item.hidden = !matches || visible >= 5
      if (!item.hidden) visible++
    }

    this.emptyTarget.hidden = visible > 0
  }
}
