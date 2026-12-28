// Capture activation before dropdowns stop propagation. Keep dismissal separate
// from tooltip-suppressed, which also represents truncation and clipboard state.
const dismissed = new Map()
const hints =
  '.tooltip-tip:not(.tooltip-tip--visible):not([data-clipboard-target~="label"]):not([role="status"]), .tooltip-card'

function dismissHints(event) {
  if (event.type === "keydown" && !["Enter", " ", "Escape"].includes(event.key)) return

  document.querySelectorAll(hints).forEach((tip) => {
    // A card that scrolls takes the pointer itself (tooltip-card--scroll,
    // modules/tooltips.css): pressing or dragging it is not an activation of
    // what it covers, and hiding it would take its scrollbar from under the
    // pointer
    if (tip.classList.contains("tooltip-card--scroll") && tip.contains(event.target)) return
    const owner = tip.closest(".tooltip-wrap") || tip.closest(".group")
    if (!owner || !(owner.matches(":hover, :focus-within") || owner.contains(event.target))) return

    tip.classList.add("tooltip-dismissed")
    dismissed.set(tip, owner)
  })
}

function restoreHints(event) {
  for (const [tip, owner] of dismissed) {
    const leftOwner = owner.contains(event.target) && !owner.contains(event.relatedTarget)
    if (!tip.isConnected || (leftOwner && !(event.type === "focusout" && owner.matches(":hover")))) {
      tip.classList.remove("tooltip-dismissed")
      dismissed.delete(tip)
    }
  }
}

function resetHints() {
  for (const tip of dismissed.keys()) tip.classList.remove("tooltip-dismissed")
  dismissed.clear()
}

document.addEventListener("pointerdown", dismissHints, true)
document.addEventListener("click", dismissHints, true)
document.addEventListener("keydown", dismissHints, true)
document.addEventListener("pointerout", restoreHints, true)
document.addEventListener("focusout", restoreHints, true)
document.addEventListener("turbo:before-cache", resetHints)
document.addEventListener("turbo:before-render", resetHints)
