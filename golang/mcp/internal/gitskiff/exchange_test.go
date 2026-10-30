package gitskiff

import (
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	internalauth "gitskiff.dev/internalauth"
)

const secret = "test-secret"

// fakeRails answers the token exchange for "good" and the API for the
// token it hands out; revoked makes the API refuse that token.
type fakeRails struct {
	t         *testing.T
	exchanges atomic.Int32
	revoked   atomic.Bool
}

func (f *fakeRails) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if r.URL.Path == exchangePath {
		if r.Header.Get(internalauth.HeaderSignature) == "" {
			f.t.Error("exchange request is not signed")
		}
		body, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(body), `"subject_token":"good"`) {
			w.WriteHeader(http.StatusBadRequest)
			_, _ = io.WriteString(w, `{"error":"invalid_grant"}`)
			return
		}
		n := f.exchanges.Add(1)
		_, _ = io.WriteString(w, `{"access_token":"api-`+strconv.Itoa(int(n))+`","expires_in":300}`)
		return
	}
	if f.revoked.Load() || !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer api-") {
		w.WriteHeader(http.StatusUnauthorized)
		_, _ = io.WriteString(w, `{"error":{"code":"unauthorized","message":"no","details":{}}}`)
		return
	}
	_, _ = io.WriteString(w, `{"token":"`+r.Header.Get("Authorization")+`"}`)
}

func setup(t *testing.T) (*Client, *fakeRails, *time.Time) {
	t.Helper()
	rails := &fakeRails{t: t}
	srv := httptest.NewServer(rails)
	t.Cleanup(srv.Close)
	c := New(srv.URL, secret, nil)
	now := time.Now()
	c.tokens.now = func() time.Time { return now }
	return c, rails, &now
}

func get(t *testing.T, c *Client, authorization string) (string, error) {
	t.Helper()
	resp, err := c.Do(t.Context(), Request{Method: http.MethodGet, Path: "/user", Authorization: authorization})
	if err != nil {
		return "", err
	}
	return string(resp.Body), nil
}

func TestReusesTheExchangedToken(t *testing.T) {
	c, rails, _ := setup(t)
	for range 3 {
		body, err := get(t, c, "Bearer good")
		if err != nil || body != `{"token":"Bearer api-1"}` {
			t.Fatalf("body %s, err %v", body, err)
		}
	}
	if got := rails.exchanges.Load(); got != 1 {
		t.Errorf("exchanged %d times, want 1", got)
	}
}

func TestRenewsBeforeExpiry(t *testing.T) {
	c, rails, now := setup(t)
	if _, err := get(t, c, "Bearer good"); err != nil {
		t.Fatal(err)
	}
	*now = now.Add(300*time.Second - renewMargin)
	body, err := get(t, c, "Bearer good")
	if err != nil || body != `{"token":"Bearer api-2"}` || rails.exchanges.Load() != 2 {
		t.Errorf("body %s, err %v, exchanges %d", body, err, rails.exchanges.Load())
	}
}

func TestForgetsATokenTheAPIRefuses(t *testing.T) {
	c, rails, _ := setup(t)
	if _, err := get(t, c, "Bearer good"); err != nil {
		t.Fatal(err)
	}
	rails.revoked.Store(true)
	var apiErr *APIError
	if _, err := get(t, c, "Bearer good"); !errors.As(err, &apiErr) || apiErr.Status != http.StatusUnauthorized {
		t.Fatalf("want a 401 APIError, got %v", err)
	}
	rails.revoked.Store(false)
	if _, err := get(t, c, "Bearer good"); err != nil || rails.exchanges.Load() != 2 {
		t.Errorf("err %v, exchanges %d, want a fresh exchange", err, rails.exchanges.Load())
	}
}

func TestRejectedTokens(t *testing.T) {
	c, _, _ := setup(t)
	for _, auth := range []string{"", "Basic x", "Bearer ", "Bearer bad"} {
		if _, err := get(t, c, auth); !errors.Is(err, ErrTokenRejected) {
			t.Errorf("auth %q: err %v, want ErrTokenRejected", auth, err)
		}
	}
}
