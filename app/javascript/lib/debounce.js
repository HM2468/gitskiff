// Shared debounce for every mutating form submission (POST / PATCH / PUT /
// DELETE) — the common industry name for double-submit protection. The
// debounce window is the request's lifetime, not a timer: the first submit
// goes out immediately and every further trigger is dropped until
// turbo:submit-end. Turbo already disables the clicked submit button, but
// three gaps remain app-wide:
//
//   1. every OTHER submit button in the form stays live, so switching to a
//      second action while the first is in flight sends another request;
//   2. the hidden synthetic form Turbo builds for data-turbo-method links
//      contains no button at all, so a fast double-click on a delete link
//      fires the request twice;
//   3. nothing marks the wait, which invites users to click again because
//      "nothing happened".
//
// The debounce closes all three without touching individual forms:
//
//   submit (capture)            → remember which button triggered the form
//   turbo:before-fetch-request  → the first mutating request opens the
//                                 debounce window, disables every submit
//                                 button and flags the trigger with
//                                 [data-submitting]; requests arriving
//                                 inside the window are canceled here —
//                                 this is the only cancelable event in
//                                 Turbo's submit chain, and never calling
//                                 detail.resume() drops the duplicate
//                                 before fetch() goes out
//   turbo:submit-end            → close the window and restore the buttons
//   turbo:before-cache          → reset state so restored snapshots are clean
//
// GET forms (search / filter auto-submit) are exempt, as is any form marked
// data-debounce="off". Fetch()-based actions in Stimulus controllers do not
// go through form submission and are out of scope.

const OPT_OUT = "[data-debounce='off']"

// `button:not([type])` defaults to type="submit" in HTML.
const SUBMIT_BUTTONS = "button[type='submit'], button:not([type]), input[type='submit']"

const triggerOf = new WeakMap()      // form → submitter of the last submit event
const debouncedForms = new Set()     // forms with a mutating request in flight
const debouncedActions = new Map()   // "METHOD URL" → form, for submitter-less forms
const lockedButtons = new WeakMap()  // form → buttons the debounce disabled

function mutatingForm(target) {
  if (!(target instanceof HTMLFormElement)) return null
  if (target.closest(OPT_OUT)) return null
  return target.getAttribute("method")?.toLowerCase() === "get" ? null : target
}

function lockButtons(form) {
  const trigger = triggerOf.get(form) || form.querySelector(SUBMIT_BUTTONS)
  const disabled = []
  for (const button of form.querySelectorAll(SUBMIT_BUTTONS)) {
    if (button.disabled) continue
    button.disabled = true
    if (button === trigger) button.setAttribute("data-submitting", "")
    disabled.push(button)
  }
  lockedButtons.set(form, disabled)
}

function endDebounce(form) {
  debouncedForms.delete(form)
  for (const [key, owner] of debouncedActions) {
    if (owner === form) debouncedActions.delete(key)
  }
  for (const button of lockedButtons.get(form) || []) {
    button.disabled = false
    button.removeAttribute("data-submitting")
  }
  lockedButtons.delete(form)
}

document.addEventListener("submit", (event) => {
  const form = mutatingForm(event.target)
  if (form && event.submitter instanceof HTMLElement) triggerOf.set(form, event.submitter)
}, true)

document.addEventListener("turbo:before-fetch-request", (event) => {
  const form = mutatingForm(event.target)
  if (!form) return

  const actionKey = `${event.detail.fetchOptions.method} ${event.detail.url}`

  // Submitter-less forms (the synthetic form behind data-turbo-method
  // links) are fresh elements on every click — a per-form window would
  // never see the second one, so they debounce on method + action instead.
  const hasSubmitButtons = form.querySelector(SUBMIT_BUTTONS) != null
  const duplicate = debouncedForms.has(form) ||
    (!hasSubmitButtons && debouncedActions.has(actionKey))

  if (duplicate) {
    event.preventDefault() // no resume() call — Turbo drops the request
    return
  }

  debouncedForms.add(form)
  if (!hasSubmitButtons) debouncedActions.set(actionKey, form)
  lockButtons(form)
})

document.addEventListener("turbo:submit-end", (event) => {
  if (event.target instanceof HTMLFormElement) endDebounce(event.target)
})

document.addEventListener("turbo:before-cache", () => {
  for (const form of [...debouncedForms]) endDebounce(form)
})
