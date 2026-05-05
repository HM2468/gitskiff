import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["submenu"]
  static values = { url: String }

  showSubmenu() {
    this.submenuTarget.classList.remove("hidden")
  }

  hideSubmenu() {
    this.submenuTarget.classList.add("hidden")
  }

  switch(event) {
    event.stopPropagation()
    const locale = event.currentTarget.dataset.localeParam
    fetch(this.urlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
      },
      body: JSON.stringify({ locale }),
    }).then((res) => {
      if (res.ok) window.location.reload()
    })
  }
}
