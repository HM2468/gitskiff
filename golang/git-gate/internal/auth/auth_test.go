package auth

import (
	"net/http/httptest"
	"testing"
)

func TestParseAuth(t *testing.T) {
	r := httptest.NewRequest("POST", "http://example.org", nil)
	r.Header.Set("X-Forwarded-For", "203.0.113.195")
	r.Header.Set("Cookie", "sessionId=38afes7a8")
	r.Header.Set("Authorization", "Basic Y29saW46MTIzNDU2")

	ac := AccessContext{}
	ac.ParseAuth(r)

	if ac.Cookie != "sessionId=38afes7a8" {
		t.Errorf("ParseAuth: expected cookie %q, got %q", "sessionId=38afes7a8", ac.Cookie)
	}
	if ac.IPOriginal != "203.0.113.195" {
		t.Errorf("ParseAuth: expected X-Forwarded-For %q, got %q", "203.0.113.195", ac.IPOriginal)
	}
	if ac.Username != "colin" {
		t.Errorf("ParseAuth: expected username %q, got %q", "colin", ac.Username)
	}
	if ac.Password != "123456" {
		t.Errorf("ParseAuth: expected password %q, got %q", "123456", ac.Password)
	}
}
