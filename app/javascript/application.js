// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"
import "lib/tooltip_dismissal"
import "lib/debounce"
import { syncTimeZoneCookie } from "lib/time_format"
import { showFlash } from "flash"

// When a fixed pagination bar is present, add matching padding-bottom to <main>
// so the last list item is never hidden behind the bar.
function reservePaginationSpace() {
  const nav  = document.querySelector("[data-pagination]")
  const main = document.querySelector("main")
  if (!main) return

  if (nav) {
    main.style.paddingBottom = `${nav.offsetHeight}px`
  } else {
    main.style.paddingBottom = ""
  }
}

document.addEventListener("turbo:load",   reservePaginationSpace)
document.addEventListener("turbo:load",   syncTimeZoneCookie)
document.addEventListener("turbo:render", reservePaginationSpace)

// Morph refreshes (turbo_refreshes_with :morph) must not collapse a <details>
// the user expanded: the server HTML never carries the "open" attribute.
document.addEventListener("turbo:before-morph-attribute", (event) => {
  if (event.target.tagName === "DETAILS" && event.detail.attributeName === "open") event.preventDefault()
})

// CI/CD result changes (Cicd::RunTransitions.broadcast) carry no markup: each
// targeted frame reloads its own data-cicd-refresh-src with the viewer's
// session, so permission-dependent controls render per user. Debounced, so a
// burst of callbacks costs one request per frame.
const cicdRefreshTimers = new WeakMap()
Turbo.StreamActions.cicd_refresh = function () {
  this.targetElements.forEach((frame) => {
    clearTimeout(cicdRefreshTimers.get(frame))
    cicdRefreshTimers.set(frame, setTimeout(() => {
      if (frame.src) frame.reload()
      else frame.src = frame.dataset.cicdRefreshSrc
    }, 300))
  })
}

// A sprint board phase move answers with streams only (the card, the progress
// bar, the counts), so its confirmation rides along as a `flash` action and is
// drawn by the shared JS flash helper the planning page calls directly.
Turbo.StreamActions.flash = function () {
  showFlash(this.getAttribute("type"), this.getAttribute("message"))
}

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
