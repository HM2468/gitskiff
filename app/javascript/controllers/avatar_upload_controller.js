import { Controller } from "@hotwired/stimulus"

// The avatar editor of the settings pages (shared/_avatar_editor): the button
// opens the file picker of the hidden input, and a chosen file is uploaded at
// once — the endpoint answers with a turbo stream that redraws the avatars of
// the page, or with a flash when the file is refused.
export default class extends Controller {
  static targets = ["input", "form"]

  pick() {
    this.inputTarget.click()
  }

  upload() {
    if (this.inputTarget.files.length > 0) this.formTarget.requestSubmit()
  }
}
