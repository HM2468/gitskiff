package main

import (
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"pushguard/internal/hookcontext"
)

func TestUpdatePropagatesAuthorizationFailureWithChecksEnabledByDefault(t *testing.T) {
	for _, tc := range []struct {
		name, body string
		status     int
		allowed    bool
	}{
		{"missing result", `{}`, 200, false},
		{"signature rejection", `{"message":"bad signature"}`, 403, false},
		{"server failure", `{"result":0}`, 500, false},
		{"empty policy", `{"result":0}`, 200, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var calls atomic.Int32
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				calls.Add(1)
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer server.Close()
			config := &Config{App: &AppVars{AuthServer: server.URL, AuthTimeout: time.Second, InternalToken: "test-only-token"}}
			ctx := hookcontext.NewHookContext()
			ctx.UserId = 1
			ctx.PathWithNamespace = "alice/demo"
			err := NewExecutor(ctx, config).Exec("refs/heads/main", hookcontext.ZERO_OID, hookcontext.ZERO_OID)
			if (err == nil) != tc.allowed || calls.Load() != 1 {
				t.Fatalf("authorization was bypassed or failure lost: calls=%d error=%v", calls.Load(), err)
			}
		})
	}
}

func TestUpdateRetainsExplicitPushChecksDisable(t *testing.T) {
	ctx := hookcontext.NewHookContext()
	ctx.PushChecks = false
	// A nil app would fail immediately if authorization were attempted.
	if err := NewExecutor(ctx, &Config{}).Exec("refs/heads/main", hookcontext.ZERO_OID, hookcontext.ZERO_OID); err != nil {
		t.Fatal(err)
	}
}
