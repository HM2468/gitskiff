package main

import (
	"net/http"

	"github.com/google/uuid"
)

// Middleware injects the standard response headers and a per-request
// id, then dispatches to the next handler.
func (app *App) Middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Request-Id", uuid.New().String())
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Server", AGENT)
		w.Header().Set("X-App-Server", AGENT)

		next.ServeHTTP(w, r)
	})
}
