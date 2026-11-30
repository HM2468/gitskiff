import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["title", "optDraft", "optPrune", "optCloseTicket"]
  static values  = { url: String, baseBranch: String, compareBranch: String }

  connect() {
    this._timer    = null
    this._bodyName = "pull_request[body]"
  }

  disconnect() {
    clearTimeout(this._timer)
  }

  scheduleSave() {
    clearTimeout(this._timer)
    this._timer = setTimeout(() => this._save(), 1500)
  }

  _bodyValue() {
    const el = this.element.querySelector(`textarea[name="${this._bodyName}"]`)
    return el ? el.value : ""
  }

  // Linked tickets: the ticket select's hidden input (comma-separated ids)
  _ticketIds() {
    const el = this.element.querySelector('input[name="pull_request[related_ticket_ids]"]')
    return el ? el.value : ""
  }

  async _save() {
    const token = document.querySelector('meta[name="csrf-token"]')?.content
    const body  = new URLSearchParams({
      base_branch:          this.baseBranchValue,
      compare_branch:       this.compareBranchValue,
      title:                this.hasTitleTarget ? this.titleTarget.value : "",
      body:                 this._bodyValue(),
      draft:                this.hasOptDraftTarget       && this.optDraftTarget.checked       ? "1" : "0",
      prune_branch:         this.hasOptPruneTarget       && this.optPruneTarget.checked       ? "1" : "0",
      close_related_ticket: this.hasOptCloseTicketTarget && this.optCloseTicketTarget.checked ? "1" : "0",
      related_ticket_ids:   this._ticketIds()
    })
    try {
      await fetch(this.urlValue, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": token },
        body: body.toString()
      })
    } catch (_) {}
  }
}
