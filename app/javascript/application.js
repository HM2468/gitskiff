// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Stick pagination to the bottom of the viewport when page content is shorter than the window.
function anchorPagination() {
  const nav = document.querySelector("[data-pagination]")
  if (!nav) return

  // Reset first so measurements are accurate
  nav.classList.remove("!fixed", "bottom-4", "left-0", "right-0", "z-10")
  nav.style.marginTop = ""

  const contentHeight = document.documentElement.scrollHeight
  const viewportHeight = window.innerHeight

  if (contentHeight <= viewportHeight) {
    nav.classList.add("!fixed", "bottom-4", "left-0", "right-0", "z-10")
  }
}

document.addEventListener("turbo:load", anchorPagination)
document.addEventListener("turbo:render", anchorPagination)

// Custom confirm dialog — replaces native window.confirm so buttons respect the page locale.
// message may be a plain string or a JSON string: { title, body } where body may contain HTML.
Turbo.config.forms.confirm = (message) => {
  return new Promise((resolve) => {
    let title = null
    let body  = message

    try {
      const parsed = JSON.parse(message)
      if (parsed && typeof parsed === "object") {
        title = parsed.title || null
        body  = parsed.body  || ""
      }
    } catch (_) {
      // plain string — use as-is
    }

    const backdrop = document.createElement("div")
    backdrop.className = "fixed inset-0 z-50 flex items-center justify-center bg-black/40"

    const dialog = document.createElement("div")
    dialog.className = "bg-white rounded-xl shadow-xl w-full max-w-sm mx-4 overflow-hidden"

    const titleHtml = title
      ? `<div class="px-6 py-4 border-b border-gray-200">
           <h2 class="text-base font-semibold text-gray-900">${title}</h2>
         </div>`
      : ""

    dialog.innerHTML = `
      ${titleHtml}
      <div class="px-6 py-5">
        <p class="text-sm text-gray-700">${body}</p>
      </div>
      <div class="flex justify-end gap-2 px-6 py-4 bg-gray-50 border-t border-gray-200">
        <button id="gs-confirm-cancel" class="btn btn-secondary btn-sm px-4"></button>
        <button id="gs-confirm-ok"     class="btn btn-danger    btn-sm px-4"></button>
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
