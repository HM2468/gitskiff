package auth

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"pushguard/internal/hookbase"
)

// Original review diagnostic #4: missing result never means authorization.
func TestReviewAuthorizationRequiresExplicitSuccess(t *testing.T) {
	for _, status := range []int{200, 401, 403, 500} {
		for _, newResponse := range []func() HookResponse{
			func() HookResponse { return &PreReceiveResult{} },
			func() HookResponse { return &UpdateResult{} },
		} {
			response := newResponse()
			if err := json.Unmarshal([]byte(`{}`), response); err != nil {
				t.Fatal(err)
			}
			if err := response.filter(status); err == nil {
				t.Errorf("%T accepted status=%d without result", response, status)
			}
		}
	}
}

func TestAuthorizationResponseContract(t *testing.T) {
	for _, responseType := range []string{"pre-receive", "update"} {
		t.Run(responseType, func(t *testing.T) {
			cases := []struct {
				name, body, contentType string
				status                  int
				allowed                 bool
			}{
				{"empty object", `{}`, "application/json", 200, false},
				{"error object", `{"message":"denied"}`, "application/json", 200, false},
				{"null body", `null`, "application/json", 200, false},
				{"null result", `{"result":null}`, "application/json", 200, false},
				{"string result", `{"result":"0"}`, "application/json", 200, false},
				{"boolean result", `{"result":false}`, "application/json", 200, false},
				{"fractional result", `{"result":0.5}`, "application/json", 200, false},
				{"denied", `{"result":1,"message":"denied"}`, "application/json", 200, false},
				{"negative result", `{"result":-1}`, "application/json", 200, false},
				{"wrong shape", `[]`, "application/json", 200, false},
				{"broken JSON", `{"result":`, "application/json", 200, false},
				{"empty body", ``, "application/json", 200, false},
				{"multiple values", `{"result":0} {"result":1}`, "application/json", 200, false},
				{"trailing corruption", `{"result":0} x`, "application/json", 200, false},
				{"wrong policy type", `{"result":0,"dirs":"private/"}`, "application/json", 200, responseType == "pre-receive"},
				{"wrong content type", `{"result":0}`, "text/html", 200, false},
				{"missing content type", `{"result":0}`, "", 200, false},
				{"unauthorized", `{"result":0}`, "application/json", 401, false},
				{"signature failure", `{"result":0}`, "application/json", 403, false},
				{"not found", `{"result":0}`, "application/json", 404, false},
				{"server failure", `{"result":0}`, "application/json", 500, false},
				{"empty policy", `{"result":0}`, "application/json", 200, true},
				{"null optional policy", `{"result":0,"dirs":null}`, "application/json", 200, true},
				{"unknown optional field", `{"result":0,"future_rule":true}`, "application/json", 200, true},
				{"normal policy", `{"result":0,"dirs":["private/"]}`, "application/json; charset=utf-8", 200, true},
				{"JSON whitespace", "{\"result\":0}\n\t", "application/json", 201, true},
			}
			for _, tc := range cases {
				t.Run(tc.name, func(t *testing.T) {
					server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
						if tc.contentType != "" {
							w.Header().Set("Content-Type", tc.contentType)
						}
						w.WriteHeader(tc.status)
						_, _ = w.Write([]byte(tc.body))
					}))
					defer server.Close()
					ac := NewAuthContext(server.URL, "regression-test", "test-only-token", time.Second)
					var response HookResponse = &PreReceiveResult{}
					if responseType == "update" {
						response = &UpdateResult{}
					}
					err := ac.SendAuth(http.MethodPost, "/authorize", struct{}{}, response)
					if (err == nil) != tc.allowed {
						t.Fatalf("allowed=%v, error=%v", tc.allowed, err)
					}
				})
			}
		})
	}
}

func TestAuthorizationDoesNotReuseEarlierSuccess(t *testing.T) {
	bodies := []string{`{"result":0,"dirs":["private/"]}`, `{"result":0}`, `{}`, `null`}
	var index atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(bodies[index.Add(1)-1]))
	}))
	defer server.Close()
	ac := NewAuthContext(server.URL, "regression-test", "test-only-token", time.Second)
	response := &UpdateResult{}
	for i := range bodies {
		err := ac.SendAuth(http.MethodPost, "/authorize", nil, response)
		if (err == nil) != (i < 2) {
			t.Fatalf("response %d: %v", i, err)
		}
		if i == 1 && len(response.ReadonlyDirs) != 0 {
			t.Fatal("retained stale readonly policy")
		}
	}
}

func TestAuthorizationRejectsTruncatedHTTPBody(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Content-Length", "100")
		_, _ = w.Write([]byte(`{"result":0}`))
	}))
	defer server.Close()
	ac := NewAuthContext(server.URL, "regression-test", "test-only-token", time.Second)
	for _, response := range []HookResponse{&PreReceiveResult{}, &UpdateResult{}} {
		if err := ac.SendAuth(http.MethodPost, "/authorize", nil, response); !errors.Is(err, io.ErrUnexpectedEOF) {
			t.Fatalf("%T did not propagate truncated body: %v", response, err)
		}
	}
}

func TestAuthorizationRejectsRedirect(t *testing.T) {
	var followed atomic.Bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/authorize" {
			http.Redirect(w, r, "/success", http.StatusFound)
			return
		}
		followed.Store(true)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"result":0}`))
	}))
	defer server.Close()
	ac := NewAuthContext(server.URL, "regression-test", "test-only-token", time.Second)
	if err := ac.SendAuth(http.MethodPost, "/authorize", nil, &UpdateResult{}); err == nil || followed.Load() {
		t.Fatalf("redirect was accepted or followed: %v", err)
	}
}

func TestAuthorizationTimeoutIsBoundedAndPropagates(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		select {
		case <-r.Context().Done():
		case <-time.After(5 * time.Second):
		}
	}))
	defer server.Close()
	ac := NewAuthContext(server.URL, "regression-test", "test-only-token", hookbase.MinAuthTimeout)
	if err := ac.SendAuth(http.MethodPost, "/authorize", nil, &UpdateResult{}); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("timeout did not propagate: %v", err)
	}
}

func TestAuthorizationRejectsInvalidTimeoutBeforeRequest(t *testing.T) {
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { calls.Add(1) }))
	defer server.Close()
	for _, timeout := range []time.Duration{-time.Second, 0, time.Nanosecond, time.Second - time.Nanosecond} {
		t.Run(fmt.Sprint(timeout), func(t *testing.T) {
			ac := NewAuthContext(server.URL, "regression-test", "test-only-token", timeout)
			if err := ac.SendAuth(http.MethodPost, "/authorize", nil, &UpdateResult{}); err == nil {
				t.Fatal("invalid timeout accepted")
			}
		})
	}
	if calls.Load() != 0 {
		t.Fatal("invalid configuration reached authorization server")
	}
}
