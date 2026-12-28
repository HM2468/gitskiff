// Double-submit protection (debounce) for the create forms of key resources,
// opt-in with data-debounce on the <form>. The window is the request's
// lifetime, not a timer: the first submit goes out immediately and every
// further submit of that form is dropped until the request ends. Other forms
// — auto-saving toggles, filters, data-turbo-method links — are untouched.
//
// Duplicates are dropped on the captured submit event, before Turbo sees
// them: Turbo takes submissions over while the event bubbles and skips
// prevented ones, so the request in flight is never stopped by a later
// submit, and no request is left waiting at turbo:before-fetch-request.
//
//   Turbo forms   turbo:submit-start → lock (after any turbo_confirm was
//                 accepted); turbo:submit-end → unlock
//   native forms  (data-turbo="false") a submit nobody canceled navigates
//                 away → lock; pageshow from the back-forward cache → unlock
//
// Locking disables every submit button of the form and marks the clicked one
// with [data-submitting] (spinner, see .btn[data-submitting]).

const FORM = "form[data-debounce]"

// `button:not([type])` defaults to type="submit" in HTML.
const SUBMIT_BUTTONS = "button[type='submit'], button:not([type]), input[type='submit']"

const inFlight = new WeakSet() // forms with a request in flight
const triggerOf = new WeakMap() // form → submitter of its last submit
const lockedButtons = new WeakMap() // form → buttons the debounce disabled

function debouncedForm(target) {
  return target instanceof HTMLFormElement && target.matches(FORM) ? target : null
}

function lock(form) {
  inFlight.add(form)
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

function unlock(form) {
  inFlight.delete(form)
  for (const button of lockedButtons.get(form) || []) {
    button.disabled = false
    button.removeAttribute("data-submitting")
  }
  lockedButtons.delete(form)
}

function unlockAll() {
  for (const form of document.querySelectorAll(FORM)) unlock(form)
}

document.addEventListener(
  "submit",
  (event) => {
    const form = debouncedForm(event.target)
    if (!form) return

    if (inFlight.has(form)) {
      event.preventDefault()
      event.stopImmediatePropagation()
      return
    }
    if (event.submitter instanceof HTMLElement) triggerOf.set(form, event.submitter)
  },
  true
)

// Last in the bubbling chain: Turbo stops the submissions it takes over
// before they get here, and a controller that handles the form itself
// cancels it, so what arrives uncanceled is a native submission.
window.addEventListener("submit", (event) => {
  const form = debouncedForm(event.target)
  if (!form || event.defaultPrevented) return

  inFlight.add(form)
  // The browser builds the form data right after this event: disabling the
  // submitter now would drop its name=value from the request.
  setTimeout(() => {
    if (inFlight.has(form)) lock(form)
  })
})

document.addEventListener("turbo:submit-start", (event) => {
  const form = debouncedForm(event.target)
  if (form) lock(form)
})

document.addEventListener("turbo:submit-end", (event) => {
  const form = debouncedForm(event.target)
  if (form) unlock(form)
})

document.addEventListener("turbo:before-cache", unlockAll)
window.addEventListener("pageshow", (event) => {
  if (event.persisted) unlockAll()
})
