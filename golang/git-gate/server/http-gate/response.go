package main

import (
	"net/http"

	"gitgate/internal/gate"
)

// renderError writes a plain-text error response.
func renderError(w http.ResponseWriter, message string, status int) {
	w.Header().Set("Content-Type", "text/plain; charset=UTF-8")
	w.WriteHeader(status)
	_, _ = w.Write([]byte(message))
}

// renderGitError writes a plain-text error response with the message
// wrapped in ANSI red, as git clients expect for remote errors.
func renderGitError(w http.ResponseWriter, message string, status int) {
	renderError(w, string(gate.ByteCat("\x1b[31m", message, "\x1b[0m")), status)
}
