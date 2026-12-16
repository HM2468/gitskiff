package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	internalauth "gitskiff.dev/internalauth"

	"gitgate/internal/auth"
	"gitgate/internal/logging"
	"gitgate/internal/proxy"
)

const (
	testToken = "test-internal-token"
	testOID   = "4bf5122f344554c53bde2ebb8cd2b7e3d1600ad631c385a5d7cce23c7785459a"
)

type memoryNonces struct {
	mu   sync.Mutex
	seen map[string]bool
}

func (s *memoryNonces) Claim(_ context.Context, nonce string, _ time.Duration) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.seen[nonce] {
		return false, nil
	}
	s.seen[nonce] = true
	return true, nil
}

type lfsRequest struct {
	method, uri, auth string
	body              string
}

// newLFSStack starts a fake Rails authorize API (alice may push, bob may
// only pull, anonymous gets 401, every answer names repository 456) and a
// fake lfsd that rejects unsigned requests, then routes a gate at both.
func newLFSStack(t *testing.T) (*httptest.Server, func() []lfsRequest) {
	t.Helper()
	return newLFSStackWithRID(t, 456)
}

// newLFSStackWithRID is newLFSStack with the repository id the fake Rails
// answers with; nil leaves it out of the answer.
func newLFSStackWithRID(t *testing.T, rid any) (*httptest.Server, func() []lfsRequest) {
	t.Helper()

	rails := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var ac auth.AccessContext
		_ = json.NewDecoder(r.Body).Decode(&ac)
		result := map[string]any{"result": 0, "path": "/repos/o/r.git", "address": "gitaly-1"}
		if rid != nil {
			result["rid"] = rid
		}
		switch {
		case ac.Username == "":
			result = map[string]any{"result": auth.Unauthorized, "message": "login required"}
		case ac.Username == "bob" && ac.Action == auth.ACTION_PUSH:
			result = map[string]any{"result": auth.AccessDenied, "message": "no push access"}
		}
		_ = json.NewEncoder(w).Encode(result)
	}))
	t.Cleanup(rails.Close)

	nonces := &memoryNonces{seen: map[string]bool{}}
	var mu sync.Mutex
	var got []lfsRequest
	lfsd := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		signed := body
		if strings.Contains(r.URL.Path, testOID) {
			signed = nil
		}
		if err := internalauth.VerifyRequest(r.Context(), nonces, testToken, r.Method, r.URL.RequestURI(),
			r.Header.Get(internalauth.HeaderTimestamp), r.Header.Get(internalauth.HeaderNonce),
			r.Header.Get(internalauth.HeaderSignature), signed); err != nil {
			http.Error(w, err.Error(), http.StatusUnauthorized)
			return
		}
		mu.Lock()
		got = append(got, lfsRequest{r.Method, r.URL.RequestURI(), r.Header.Get("Authorization"), string(body)})
		mu.Unlock()
		if r.Method == http.MethodGet {
			http.Redirect(w, r, "https://storage.example/object", http.StatusTemporaryRedirect)
			return
		}
		w.Header().Set("Content-Type", lfsMediaType)
		_, _ = w.Write([]byte(`{"objects":[]}`))
	}))
	t.Cleanup(lfsd.Close)

	logger = &logging.Slot{StdLog: true}
	if err := logger.Init(); err != nil {
		t.Fatal(err)
	}
	config = &Config{
		App:       &AppVars{AuthServer: rails.URL, InternalToken: testToken, BasicRealm: `Basic realm="gitskiff"`},
		AuthCache: &AuthCacheVars{},
		GRPC:      &proxy.GRPCVars{},
		LFS:       &LFSVars{Server: lfsd.URL},
	}
	app, err := NewApp()
	if err != nil {
		t.Fatal(err)
	}
	gate := httptest.NewServer(app.router)
	t.Cleanup(gate.Close)

	return gate, func() []lfsRequest {
		mu.Lock()
		defer mu.Unlock()
		return append([]lfsRequest(nil), got...)
	}
}

func doLFS(t *testing.T, method, url, user, body string) *http.Response {
	t.Helper()
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	if user != "" {
		req.SetBasicAuth(user, "secret")
	}
	resp, err := (&http.Client{CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = resp.Body.Close() })
	return resp
}

func TestLFSBatchIsAuthorizedAndSigned(t *testing.T) {
	gate, got := newLFSStack(t)
	batch := `{"operation":"upload","objects":[]}`

	resp := doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "alice", batch)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("alice upload batch: status = %d", resp.StatusCode)
	}
	reqs := got()
	if len(reqs) != 1 || reqs[0].uri != "/internal/repos/456/o/r.git/info/lfs/objects/batch" || reqs[0].body != batch {
		t.Fatalf("lfsd got %+v", reqs)
	}
	if !strings.HasPrefix(reqs[0].auth, "Basic ") {
		t.Errorf("client Authorization not forwarded: %q", reqs[0].auth)
	}

	resp = doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "bob", batch)
	if resp.StatusCode != http.StatusForbidden || resp.Header.Get("Content-Type") != lfsMediaType {
		t.Errorf("bob upload batch: status = %d, type = %q", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
	resp = doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "bob", `{"operation":"download"}`)
	if resp.StatusCode != http.StatusOK {
		t.Errorf("bob download batch: status = %d", resp.StatusCode)
	}

	resp = doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "", batch)
	if resp.StatusCode != http.StatusUnauthorized || resp.Header.Get("LFS-Authenticate") == "" {
		t.Errorf("anonymous: status = %d, LFS-Authenticate = %q", resp.StatusCode, resp.Header.Get("LFS-Authenticate"))
	}

	resp = doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "alice", `{"operation":"delete"}`)
	if resp.StatusCode != http.StatusBadRequest {
		t.Errorf("bad operation: status = %d", resp.StatusCode)
	}
	if n := len(got()); n != 2 {
		t.Errorf("lfsd saw %d requests, want 2 (rejected ones never reach it)", n)
	}
}

func TestLFSObjectsStreamWithoutBodySignature(t *testing.T) {
	gate, got := newLFSStack(t)
	objectURL := gate.URL + "/o/r.git/info/lfs/objects/" + testOID

	resp := doLFS(t, http.MethodPut, objectURL, "alice", "object-bytes")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("alice PUT: status = %d", resp.StatusCode)
	}
	if reqs := got(); len(reqs) != 1 || reqs[0].uri != "/internal/repos/456"+strings.TrimPrefix(objectURL, gate.URL) || reqs[0].body != "object-bytes" {
		t.Fatalf("lfsd got %+v", reqs)
	}

	resp = doLFS(t, http.MethodPut, objectURL, "bob", "object-bytes")
	if resp.StatusCode != http.StatusForbidden {
		t.Errorf("bob PUT: status = %d", resp.StatusCode)
	}

	resp = doLFS(t, http.MethodGet, objectURL, "bob", "")
	if resp.StatusCode != http.StatusTemporaryRedirect || resp.Header.Get("Location") != "https://storage.example/object" {
		t.Errorf("bob GET: status = %d, Location = %q (lfsd redirects must reach the client)", resp.StatusCode, resp.Header.Get("Location"))
	}
}

func TestLFSDisabledWithoutServer(t *testing.T) {
	gate, _ := newLFSStack(t)
	config.LFS.Server = ""

	resp := doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "alice", `{"operation":"download"}`)
	if resp.StatusCode != http.StatusNotFound || resp.Header.Get("Content-Type") != lfsMediaType {
		t.Errorf("status = %d, type = %q", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
}

// lfsd keys repositories by the id of the authorize answer; without one
// the request cannot be forwarded and lfsd never sees it.
func TestLFSRequiresRepositoryID(t *testing.T) {
	for name, rid := range map[string]any{"missing": nil, "zero": 0, "negative": -1} {
		t.Run(name, func(t *testing.T) {
			gate, got := newLFSStackWithRID(t, rid)

			resp := doLFS(t, http.MethodPost, gate.URL+"/o/r.git/info/lfs/objects/batch", "alice", `{"operation":"download"}`)
			if resp.StatusCode != http.StatusBadGateway || resp.Header.Get("Content-Type") != lfsMediaType {
				t.Errorf("status = %d, type = %q", resp.StatusCode, resp.Header.Get("Content-Type"))
			}
			if n := len(got()); n != 0 {
				t.Errorf("lfsd saw %d requests, want 0", n)
			}
		})
	}
}
