package main

import (
	"net/http/httptest"
	"testing"
)

func TestRenderError(t *testing.T) {
	rec := httptest.NewRecorder()
	renderError(rec, "not found", 404)

	if rec.Code != 404 {
		t.Errorf("renderError: status = %d, want 404", rec.Code)
	}
	if body := rec.Body.String(); body != "not found" {
		t.Errorf("renderError: body = %q, want %q", body, "not found")
	}
}

func TestRenderGitError(t *testing.T) {
	rec := httptest.NewRecorder()
	renderGitError(rec, "denied", 403)

	if rec.Code != 403 {
		t.Errorf("renderGitError: status = %d, want 403", rec.Code)
	}
	if want := "\x1b[31mdenied\x1b[0m"; rec.Body.String() != want {
		t.Errorf("renderGitError: body = %q, want %q", rec.Body.String(), want)
	}
}
