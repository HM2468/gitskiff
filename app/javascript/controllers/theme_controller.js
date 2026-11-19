import { Controller } from "@hotwired/stimulus"

// Header avatar menu → Theme: saves the choice (Users::ThemeService, like
// the locale) and applies it at once — a theme only swaps the chrome tokens
// under <html data-theme>, so unlike a locale change no reload is needed.
export default class extends Controller {
  static targets = ["option"]
  static values = { url: String }

  switch(event) {
    event.stopPropagation()
    const theme = event.currentTarget.dataset.themeParam
    fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
      },
      body: JSON.stringify({ theme }),
    }).then((res) => {
      if (!res.ok) return
      document.documentElement.dataset.theme = theme
      this.optionTargets.forEach((option) => {
        const selected = option.dataset.themeParam === theme
        option.classList.toggle("selected", selected)
        option.setAttribute("aria-checked", String(selected))
      })
    })
  }
}
