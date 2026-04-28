// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Custom confirm dialog — replaces native window.confirm so buttons respect the page locale
Turbo.config.forms.confirm = (message) => {
  return new Promise((resolve) => {
    const backdrop = document.createElement("div")
    backdrop.className = "fixed inset-0 z-50 flex items-center justify-center bg-black/40"

    const dialog = document.createElement("div")
    dialog.className = "bg-white rounded-xl shadow-xl px-6 py-5 max-w-sm w-full mx-4"
    dialog.innerHTML = `
      <p class="text-sm text-gray-800 mb-5">${message}</p>
      <div class="flex justify-end gap-2">
        <button id="gs-confirm-cancel" class="btn btn-secondary btn-sm px-4"></button>
        <button id="gs-confirm-ok"     class="btn btn-primary  btn-sm px-4"></button>
      </div>
    `

    const meta = document.querySelector('meta[name="confirm-labels"]')
    const labels = meta ? JSON.parse(meta.content) : {}
    dialog.querySelector("#gs-confirm-cancel").textContent = labels.cancel || "Cancel"
    dialog.querySelector("#gs-confirm-ok").textContent     = labels.ok     || "OK"

    backdrop.appendChild(dialog)
    document.body.appendChild(backdrop)

    const close = (result) => { backdrop.remove(); resolve(result) }
    dialog.querySelector("#gs-confirm-cancel").addEventListener("click", () => close(false))
    dialog.querySelector("#gs-confirm-ok").addEventListener("click",     () => close(true))
    backdrop.addEventListener("click", (e) => { if (e.target === backdrop) close(false) })
  })
}
