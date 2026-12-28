import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String, repoId: Number, teamId: Number }

  connect() {
    if (document.documentElement.hasAttribute("data-turbo-preview")) return
    if (!this.hasRepoIdValue && !this.hasTeamIdValue) return

    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
    if (!csrfToken) return

    fetch(this.urlValue, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
      body: JSON.stringify({
        repo_id: this.hasRepoIdValue ? this.repoIdValue : undefined,
        team_id: this.hasTeamIdValue ? this.teamIdValue : undefined,
      }),
    }).catch((error) => console.error("Could not record navigation visit", error))
  }
}
