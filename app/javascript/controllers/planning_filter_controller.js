import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Turns a ui_select_dropdown change into a turbo-frame navigation that
// updates one query param (and resets pagination) on the planning page.
export default class extends Controller {
  static values = { param: String }

  apply(event) {
    const url = new URL(window.location.href)
    const value = event.target.value
    if (value) {
      url.searchParams.set(this.paramValue, value)
    } else {
      url.searchParams.delete(this.paramValue)
    }
    url.searchParams.delete("page")
    Turbo.visit(url.toString(), { frame: "planning_backlog" })
  }
}
