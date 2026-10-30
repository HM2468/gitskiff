package server

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	internalauth "gitskiff.dev/internalauth"

	"gitskiff.dev/mcp/internal/gitskiff"
	"gitskiff.dev/mcp/internal/oauth"
	"gitskiff.dev/mcp/internal/tools"
)

const (
	secret    = "test-secret"
	publicURL = "http://mcp.example/mcp"
)

type memoryNonces struct {
	mu   sync.Mutex
	seen map[string]bool
}

func (m *memoryNonces) Claim(_ context.Context, nonce string, _ time.Duration) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.seen[nonce] {
		return false, nil
	}
	m.seen[nonce] = true
	return true, nil
}

// fakeRails verifies the internal signature on /api/v1/internal requests,
// like InternalSignature does, refuses it on /api/v2 (which only takes the
// exchanged API token) and serves canned responses.
type fakeRails struct {
	t         *testing.T
	nonces    *memoryNonces
	apiCalls  atomic.Int32
	exchanges atomic.Int32
}

func (f *fakeRails) verify(w http.ResponseWriter, r *http.Request) ([]byte, bool) {
	body, _ := io.ReadAll(r.Body)
	err := internalauth.VerifyRequest(r.Context(), f.nonces, secret, r.Method, r.URL.RequestURI(),
		r.Header.Get(internalauth.HeaderTimestamp), r.Header.Get(internalauth.HeaderNonce),
		r.Header.Get(internalauth.HeaderSignature), body)
	if err != nil {
		f.t.Errorf("bad signature on %s %s: %v", r.Method, r.URL.Path, err)
		http.Error(w, "bad signature", http.StatusForbidden)
		return nil, false
	}
	return body, true
}

func (f *fakeRails) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	if !strings.HasPrefix(r.URL.Path, "/api/v1/internal/") {
		f.serveAPI(w, r)
		return
	}
	body, ok := f.verify(w, r)
	if !ok {
		return
	}
	if r.URL.Path == "/api/v1/internal/oauth/exchange" {
		f.exchanges.Add(1)
		var in struct {
			SubjectToken string `json:"subject_token"`
		}
		_ = json.Unmarshal(body, &in)
		if in.SubjectToken != "good" {
			w.WriteHeader(http.StatusBadRequest)
			_, _ = io.WriteString(w, `{"error":"invalid_grant"}`)
			return
		}
		_, _ = io.WriteString(w, `{"access_token":"api-good","token_type":"Bearer","expires_in":300,"scope":"repo:read user:read"}`)
		return
	}
	if r.URL.Path == "/api/v1/internal/oauth/introspect" {
		var in struct{ Token, Resource string }
		_ = json.Unmarshal(body, &in)
		if in.Token == "good" && in.Resource == publicURL {
			_, _ = io.WriteString(w, `{"active":true,"sub":"7","username":"alice","scope":"repo:read user:read","aud":"`+publicURL+`","exp":null}`)
			return
		}
		_, _ = io.WriteString(w, `{"active":false}`)
		return
	}
	w.WriteHeader(http.StatusNotFound)
}

func (f *fakeRails) serveAPI(w http.ResponseWriter, r *http.Request) {
	f.apiCalls.Add(1)
	if got := r.Header.Get("Authorization"); got != "Bearer api-good" {
		f.t.Errorf("API call without the exchanged API token: %q", got)
	}
	if r.Header.Get(internalauth.HeaderSignature) != "" {
		f.t.Errorf("API call must not carry the internal signature")
	}
	switch r.URL.Path {
	case "/api/v2/namespaces/acme/repos/widget/tree":
		if r.URL.Query().Get("ref") != "main" || r.URL.Query().Get("path") != "docs/api" {
			f.t.Errorf("unexpected query %s", r.URL.RawQuery)
		}
		w.Header().Set("X-Total-Count", "1")
		w.Header().Set("X-Total-Pages", "1")
		_, _ = io.WriteString(w, `[{"name":"README.md","type":"blob"}]`)
	default:
		w.WriteHeader(http.StatusNotFound)
		_, _ = io.WriteString(w, `{"error":{"code":"not_found","message":"Resource not found","details":{}}}`)
	}
}

type bearer struct{ token string }

func (b bearer) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer "+b.token)
	return http.DefaultTransport.RoundTrip(r)
}

func setup(t *testing.T) (*httptest.Server, *fakeRails) {
	t.Helper()
	rails := &fakeRails{t: t, nonces: &memoryNonces{seen: map[string]bool{}}}
	railsSrv := httptest.NewServer(rails)
	t.Cleanup(railsSrv.Close)

	handler, err := New(Options{
		Name:                "gitskiff-mcp",
		Version:             "test",
		PublicURL:           publicURL,
		AuthorizationServer: "http://gitskiff.example",
		Verifier:            oauth.NewVerifier(oauth.Options{RailsURL: railsSrv.URL, InternalToken: secret, Resource: publicURL}).Verify,
		Tools:               &tools.Deps{Client: gitskiff.New(railsSrv.URL, secret, nil), MaxResultBytes: 1 << 20},
	})
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	return srv, rails
}

func connect(t *testing.T, srv *httptest.Server, token string) *mcp.ClientSession {
	t.Helper()
	client := mcp.NewClient(&mcp.Implementation{Name: "test-client", Version: "1"}, nil)
	session, err := client.Connect(t.Context(), &mcp.StreamableClientTransport{
		Endpoint:   srv.URL + "/mcp",
		HTTPClient: &http.Client{Transport: bearer{token}},
	}, nil)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	t.Cleanup(func() { _ = session.Close() })
	return session
}

func callTool(t *testing.T, s *mcp.ClientSession, name string, args map[string]any) (string, bool) {
	t.Helper()
	res, err := s.CallTool(t.Context(), &mcp.CallToolParams{Name: name, Arguments: args})
	if err != nil {
		t.Fatalf("call %s: %v", name, err)
	}
	var text strings.Builder
	for _, c := range res.Content {
		if tc, ok := c.(*mcp.TextContent); ok {
			text.WriteString(tc.Text)
		}
	}
	return text.String(), res.IsError
}

func TestRejectsMissingAndInvalidTokens(t *testing.T) {
	srv, _ := setup(t)
	for _, auth := range []string{"", "Bearer bad"} {
		req, _ := http.NewRequest(http.MethodPost, srv.URL+"/mcp", strings.NewReader(`{}`))
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		_ = resp.Body.Close()
		if resp.StatusCode != http.StatusUnauthorized {
			t.Errorf("auth %q: status %d, want 401", auth, resp.StatusCode)
		}
		want := `resource_metadata="http://mcp.example/.well-known/oauth-protected-resource/mcp"`
		if got := resp.Header.Get("WWW-Authenticate"); !strings.Contains(got, want) {
			t.Errorf("auth %q: WWW-Authenticate %q lacks %s", auth, got, want)
		}
	}
}

func TestProtectedResourceMetadata(t *testing.T) {
	srv, _ := setup(t)
	resp, err := http.Get(srv.URL + "/.well-known/oauth-protected-resource/mcp")
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = resp.Body.Close() }()
	var meta struct {
		Resource             string   `json:"resource"`
		AuthorizationServers []string `json:"authorization_servers"`
		ScopesSupported      []string `json:"scopes_supported"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&meta); err != nil {
		t.Fatal(err)
	}
	if meta.Resource != publicURL || len(meta.AuthorizationServers) != 1 || meta.AuthorizationServers[0] != "http://gitskiff.example" {
		t.Errorf("unexpected metadata %+v", meta)
	}
	if !strings.Contains(strings.Join(meta.ScopesSupported, " "), "repo:read") {
		t.Errorf("scopes_supported %v lacks repo:read", meta.ScopesSupported)
	}
}

func TestToolsOverSession(t *testing.T) {
	srv, rails := setup(t)
	session := connect(t, srv, "good")

	list, err := session.ListTools(t.Context(), nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(list.Tools) != len(tools.Specs()) {
		t.Errorf("listed %d tools, want %d", len(list.Tools), len(tools.Specs()))
	}
	var tree *mcp.Tool
	for _, tool := range list.Tools {
		if tool.Name == "get_tree" {
			tree = tool
		}
	}
	if tree == nil {
		t.Fatal("get_tree is not listed")
	}
	schema, _ := json.Marshal(tree.InputSchema)
	if !strings.Contains(string(schema), `"required":["namespace","repo"]`) {
		t.Errorf("get_tree schema should require the embedded repo ref: %s", schema)
	}

	text, isErr := callTool(t, session, "get_tree", map[string]any{"namespace": "acme", "repo": "widget", "ref": "main", "path": "docs/api"})
	if isErr || !strings.Contains(text, `"items":[{"name":"README.md"`) || !strings.Contains(text, `"total_count":1`) {
		t.Errorf("get_tree: isError=%v text=%s", isErr, text)
	}

	text, isErr = callTool(t, session, "get_repo", map[string]any{"namespace": "acme", "repo": "missing"})
	if !isErr || !strings.Contains(text, "404 not_found") {
		t.Errorf("get_repo on a missing repo: isError=%v text=%s", isErr, text)
	}

	before := rails.apiCalls.Load()
	text, isErr = callTool(t, session, "create_team_ticket", map[string]any{"team": "acme", "title": "x", "ticket_type_id": 1})
	if !isErr || !strings.Contains(text, "ticket:write") {
		t.Errorf("create_team_ticket without scope: isError=%v text=%s", isErr, text)
	}
	text, isErr = callTool(t, session, "get_repo", map[string]any{"namespace": "..", "repo": "widget"})
	if !isErr || !strings.Contains(text, "invalid namespace") {
		t.Errorf("get_repo with a traversal segment: isError=%v text=%s", isErr, text)
	}
	if rails.apiCalls.Load() != before {
		t.Error("rejected calls must not reach Rails")
	}
	if got := rails.exchanges.Load(); got != 1 {
		t.Errorf("exchanged the token %d times, want 1 (cached)", got)
	}
}
