// Turbo 8 treats a link to an anchor of the current page as a visit: it fetches
// and renders the whole page again, seconds on a large commit diff. Cancelling
// turbo:click hands the click back to the browser, which only scrolls; anchor:jump
// tells the page that this scroll is not the reader's.
document.addEventListener("turbo:click", (event) => {
  const [page, anchor] = event.detail.url.split("#")
  if (anchor === undefined || page !== window.location.href.split("#")[0]) return
  event.preventDefault()
  document.dispatchEvent(new CustomEvent("anchor:jump"))
})
