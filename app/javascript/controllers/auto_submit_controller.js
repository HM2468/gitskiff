import { Controller } from "@hotwired/stimulus"

// Submits the surrounding form as soon as one of its inputs changes. A search
// box (shared/_search_box, search_box_controller) is left alone: it submits
// the form itself after its pause, and its own `change` event must not send
// the form a second time.
export default class extends Controller {
  submit(event) {
    if (event?.target?.matches?.("[data-search-box-target~='input']")) return
    this.element.requestSubmit()
  }
}
