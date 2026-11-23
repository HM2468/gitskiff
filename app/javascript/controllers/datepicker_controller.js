import { Controller } from "@hotwired/stimulus"
import flatpickr from "flatpickr"

export default class extends Controller {
  static targets = ["input", "resetButton", "display", "trigger"]
  static values = {
    mode:                 { type: String, default: "single" },
    startName:            String,
    endName:              String,
    altInputClass:        { type: String, default: "text-sm font-medium text-gray-700 focus:outline-none focus:ring-0 border-0 p-0 w-full cursor-pointer bg-white" },
    altFormat:            { type: String, default: "d M Y" },
    wrapperAdditionalClass: { type: String, default: "w-full" },
    minDate:              { type: String, default: "1970-01-01" },
    maxDate:              String,
    resetStartDate:       String,
    resetEndDate:         String,
    autoSubmit:           { type: Boolean, default: false },
    appendToClosestDialog: { type: Boolean, default: false },
  }

  connect() {
    const options = {
      altInput:    true,
      altFormat:   this.altFormatValue,
      altInputClass: this.altInputClassValue,
      dateFormat:  "Y-m-d",
      clickOpens:  true,
      position:    "auto right",
      locale:      { rangeSeparator: " – " },
      minDate:     this.minDateValue,
      maxDate:     this.hasMaxDateValue ? this.maxDateValue : new Date(),
    }

    // A <dialog> opened with showModal() lives in the browser top layer; a
    // flatpickr calendar appended to <body> renders underneath it, and
    // absolute positioning inside a transformed dialog is unreliable. Render
    // the calendar statically right below the input instead — it stays in
    // the dialog's own flow and layering.
    if (this.appendToClosestDialogValue) {
      options.static = true
      options.position = "above"
    }

    if (this.modeValue === "range") {
      options.mode = "range"
      options.onChange = this.handleRangeChange.bind(this)

      const startField = this.element.querySelector(`input[name="${this.startNameValue}"]`)
      const endField   = this.element.querySelector(`input[name="${this.endNameValue}"]`)
      if (startField?.value && endField?.value) {
        options.defaultDate = [startField.value, endField.value]
      }
    }

    if (this.hasDisplayTarget) {
      options.altInput  = false
      options.onChange  = (selectedDates) => {
        this.updateDisplay(selectedDates)
        if (this.modeValue === "range" && selectedDates.length === 2) {
          this.handleRangeChange(selectedDates)
        } else if (this.modeValue === "single" && selectedDates.length === 1) {
          this._dispatchDateChange(selectedDates[0])
        }
      }
    }

    this.fp = flatpickr(this.inputTarget, options)
    // flatpickr marks its visible input readonly (no typing, picker only);
    // tag it so forms.css keeps the editable input surface instead of the
    // inert readonly look.
    this.fp._input.classList.add("datepicker-input")

    if (this.hasDisplayTarget && options.defaultDate) {
      this.updateDisplay(this.fp.selectedDates)
    }

    const wrapper = this.inputTarget.parentElement
    if (wrapper?.classList.contains("flatpickr-wrapper") && this.wrapperAdditionalClassValue) {
      wrapper.classList.add(...this.wrapperAdditionalClassValue.split(" ").filter(c => c.trim()))
    }

    // Without a trigger target the whole element opens the picker; with
    // one (e.g. a calendar icon button) only clicks inside it do.
    if (this.hasTriggerTarget) {
      this.triggerTarget.classList.add("cursor-pointer")
    } else {
      this.element.classList.add("cursor-pointer")
    }
    this._handleClick = this.handleClick.bind(this)
    this.element.addEventListener("click", this._handleClick)
  }

  handleClick(event) {
    const isAltInput    = this.fp.altInput && event.target === this.fp.altInput
    const isInput       = event.target === this.inputTarget
    const isResetButton = this.hasResetButtonTarget && this.resetButtonTarget.contains(event.target)
    if (this.hasTriggerTarget && !this.triggerTarget.contains(event.target)) return
    if (!isAltInput && !isInput && !isResetButton) this.fp.open()
  }

  handleRangeChange(selectedDates) {
    if (selectedDates.length !== 2) return
    const [start, end]  = selectedDates
    const startField    = this.element.querySelector(`input[name="${this.startNameValue}"]`)
    const endField      = this.element.querySelector(`input[name="${this.endNameValue}"]`)
    if (startField) startField.value = this._formatDate(start)
    if (endField)   endField.value   = this._formatDate(end)
    this._dispatchChange(startField?.value, endField?.value)
  }

  reset(event) {
    event.stopPropagation()
    if (this.modeValue !== "range") return

    const startField = this.element.querySelector(`input[name="${this.startNameValue}"]`)
    const endField   = this.element.querySelector(`input[name="${this.endNameValue}"]`)
    const rs = this.hasResetStartDateValue ? this.resetStartDateValue : ""
    const re = this.hasResetEndDateValue   ? this.resetEndDateValue   : ""
    if (startField) startField.value = rs
    if (endField)   endField.value   = re
    rs && re ? this.fp.setDate([rs, re], true) : this.fp.clear()
    this._dispatchChange(startField?.value, endField?.value)
  }

  updateDisplay(selectedDates) {
    if (!this.hasDisplayTarget) return
    if (!selectedDates?.length) {
      this.displayTarget.textContent = this.displayTarget.dataset.placeholder || ""
      return
    }
    const fmt   = this.altFormatValue
    const start = this.fp.formatDate(selectedDates[0], fmt)
    const end   = selectedDates[1] ? this.fp.formatDate(selectedDates[1], fmt) : null
    this.displayTarget.textContent = end ? `${start} – ${end}` : start
  }

  _formatDate(date) {
    const y = date.getFullYear()
    const m = String(date.getMonth() + 1).padStart(2, "0")
    const d = String(date.getDate()).padStart(2, "0")
    return `${y}-${m}-${d}`
  }

  _dispatchChange(startDate, endDate) {
    this.dispatch("date-range-change", { bubbles: true, detail: { startDate, endDate } })
    if (this.autoSubmitValue) {
      const form = this.element.closest("form")
      if (form) form.requestSubmit()
    }
  }

  // Single-date display pickers (e.g. inline sprint date editing) listen
  // for this to save the picked date; detail.date is the "Y-m-d" value.
  _dispatchDateChange(date) {
    this.dispatch("date-change", { bubbles: true, detail: { date: this._formatDate(date) } })
  }

  disconnect() {
    this.element.removeEventListener("click", this._handleClick)
    this.fp?.destroy()
  }
}
