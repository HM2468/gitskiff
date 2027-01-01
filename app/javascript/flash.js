// Shared client-side flash helper — renders into the same
// [data-flash-container] the server-rendered flashes use (see
// app/views/layouts/_flash.html.erb), so JS-driven and Turbo-rendered
// flashes look and behave identically (auto-dismiss via the `flash`
// Stimulus controller).
export function showFlash(type, message) {
  if (!message) return

  const container = flashContainer()
  const flash = document.createElement("div")
  flash.id = `flash-${type}-${Date.now()}`
  flash.className = flashClass(type)
  flash.dataset.controller = "flash"
  flash.dataset.flashDurationValue = "3000"

  const text = document.createElement("span")
  text.className = "flex-1"
  renderMessageWithEmphasis(text, message)

  const button = document.createElement("button")
  button.type = "button"
  button.className = "ml-3 text-current opacity-50 hover:opacity-100 leading-none"
  button.dataset.action = "flash#dismiss"
  button.textContent = "×"

  flash.append(text, button)
  container.appendChild(flash)
}

export function renderMessageWithEmphasis(element, message) {
  const text = String(message)
  // Same source as Gitskiff::Regex::FLASH_QUOTED_OBJECT (test/lib/gitskiff/regex_test.rb)
  const quoted =
    /"([^"\n]+)"|(?<![\p{L}\p{N}_])'([^\n]+?)'(?![\p{L}\p{N}_])|“([^”\n]+)”|‘([^’\n]+)’|「([^」\n]+)」|『([^』\n]+)』/gu
  let offset = 0
  element.replaceChildren()

  for (const match of text.matchAll(quoted)) {
    element.append(text.slice(offset, match.index))
    const emphasis = document.createElement("em")
    const strong = document.createElement("strong")
    strong.textContent = match.slice(1).find((value) => value !== undefined)
    emphasis.append(strong)
    element.append(emphasis)
    offset = match.index + match[0].length
  }
  element.append(text.slice(offset))
}

function flashContainer() {
  let container = document.querySelector("[data-flash-container]")

  if (!container) {
    container = document.createElement("div")
    container.dataset.flashContainer = ""
    container.className =
      "fixed top-4 left-1/2 -translate-x-1/2 z-50 flex flex-col gap-2 w-full max-w-3xl px-4 pointer-events-none"
    document.body.appendChild(container)
  }

  return container
}

function flashClass(type) {
  const base = "pointer-events-auto flex items-center w-full px-4 py-3 rounded-xl shadow-lg text-sm"
  const variants = {
    notice: "bg-success-bg text-success border border-success-border",
    alert: "bg-danger-bg text-danger border border-danger-border",
    info: "bg-info-bg text-info border border-info-border",
  }

  return `${base} ${variants[type] || variants.info}`
}
