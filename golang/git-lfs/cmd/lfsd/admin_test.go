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

	"github.com/flamego/flamego"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	internalauth "gitskiff.dev/internalauth"
	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/logx"
)

const testSecret = "test-internal-token"

type memoryNonceStore struct {
	mu   sync.Mutex
	seen map[string]bool
}

func (s *memoryNonceStore) Claim(_ context.Context, nonce string, _ time.Duration) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.seen[nonce] {
		return false, nil
	}
	s.seen[nonce] = true
	return true, nil
}

// newSignedServer mounts an echo handler behind both signature variants.
func newSignedServer(t *testing.T) *httptest.Server {
	store := &memoryNonceStore{seen: map[string]bool{}}
	echo := func(c flamego.Context) {
		body, _ := io.ReadAll(c.Request().Body().ReadCloser())
		_, _ = c.ResponseWriter().Write(body)
	}
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	f.Post("/body", requireInternalSignature(testSecret, store), echo)
	f.Put("/object", requireInternalSignatureNoBody(testSecret, store), echo)
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return srv
}

func doSigned(t *testing.T, method, url, body string, signedBody []byte) *http.Response {
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	require.NoError(t, err)
	internalauth.SignRequest(req, testSecret, signedBody)
	resp, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	t.Cleanup(func() { _ = resp.Body.Close() })
	return resp
}

func TestRequireInternalSignatureCoversBody(t *testing.T) {
	srv := newSignedServer(t)

	resp := doSigned(t, http.MethodPost, srv.URL+"/body", `{"a":1}`, []byte(`{"a":1}`))
	assert.Equal(t, http.StatusOK, resp.StatusCode)
	got, _ := io.ReadAll(resp.Body)
	assert.Equal(t, `{"a":1}`, string(got), "the body is restored for the handler")

	resp = doSigned(t, http.MethodPost, srv.URL+"/body", `{"a":2}`, []byte(`{"a":1}`))
	assert.Equal(t, http.StatusUnauthorized, resp.StatusCode, "a tampered body is rejected")

	resp, err := http.Post(srv.URL+"/body", "application/json", strings.NewReader(`{}`))
	require.NoError(t, err)
	_ = resp.Body.Close()
	assert.Equal(t, http.StatusUnauthorized, resp.StatusCode, "an unsigned request is rejected")
}

func TestRequireInternalSignatureNoBodyStreamsObject(t *testing.T) {
	srv := newSignedServer(t)

	resp := doSigned(t, http.MethodPut, srv.URL+"/object", "object-bytes", nil)
	assert.Equal(t, http.StatusOK, resp.StatusCode)
	got, _ := io.ReadAll(resp.Body)
	assert.Equal(t, "object-bytes", string(got))

	req, err := http.NewRequest(http.MethodPut, srv.URL+"/object", strings.NewReader("object-bytes"))
	require.NoError(t, err)
	resp, err = http.DefaultClient.Do(req)
	require.NoError(t, err)
	_ = resp.Body.Close()
	assert.Equal(t, http.StatusUnauthorized, resp.StatusCode, "an unsigned request is rejected")
}

func TestAttachmentDisposition(t *testing.T) {
	const oid = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	cases := map[string]string{
		"plain name":          "attachment; filename=video.mp4",
		"last path element":   `attachment; filename="demo final.mp4"`,
		"quotes and controls": "attachment; filename=evil___name.mp4",
		"non-ASCII name":      "attachment; filename*=utf-8''%E8%A7%86%E9%A2%91.mp4",
		"empty falls back":    "attachment; filename=" + oid,
		"dot falls back":      "attachment; filename=" + oid,
		"dotdot falls back":   "attachment; filename=" + oid,
	}
	inputs := map[string]string{
		"plain name":          "video.mp4",
		"last path element":   "docs/demo final.mp4",
		"quotes and controls": "evil\"\r\nname.mp4",
		"non-ASCII name":      "视频.mp4",
		"empty falls back":    "",
		"dot falls back":      ".",
		"dotdot falls back":   "..",
	}
	for name, want := range cases {
		t.Run(name, func(t *testing.T) {
			assert.Equal(t, want, attachmentDisposition(inputs[name], oid))
		})
	}
}

// Every route names the repository by its gitskiff id, which the caller
// put there after authorizing the request; a value that is not a positive
// integer is refused before anything is looked up.
func TestRoutesRequireRepositoryID(t *testing.T) {
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	store := &memoryNonceStore{seen: map[string]bool{}}
	signed := requireInternalSignature(testSecret, store)
	f.Group("/admin/repos/{rid}", func() {
		f.Get("/objects", serveAdminRepoObjects(nil))
		f.Delete("/links", serveAdminUnlinkRepo(nil))
		f.Post("/objects/missing", serveAdminMissingObjects(nil))
	}, signed)
	f.Get("/internal/transfer/{rid}", serveTransfer(nil, nil, 0))
	f.Group("/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects", func() {
		f.Post("/batch", serveBatch(nil, "", 0))
	})
	srv := httptest.NewServer(f)
	defer srv.Close()

	cases := []struct {
		method, path string
		sign         bool
	}{
		{http.MethodGet, "/admin/repos/owner/objects", true},
		{http.MethodGet, "/admin/repos/0/objects", true},
		{http.MethodDelete, "/admin/repos/-1/links", true},
		{http.MethodPost, "/admin/repos/0/objects/missing", true},
		{http.MethodGet, "/internal/transfer/12x?operation=upload", false},
		{http.MethodPost, "/internal/repos/x/owner/repo/info/lfs/objects/batch", false},
		{http.MethodPost, "/internal/repos/0/owner/repo/info/lfs/objects/batch", false},
	}
	for _, tc := range cases {
		t.Run(tc.method+" "+tc.path, func(t *testing.T) {
			body := `{"operation":"download","objects":[]}`
			var resp *http.Response
			if tc.sign {
				resp = doSigned(t, tc.method, srv.URL+tc.path, body, []byte(body))
			} else {
				req, err := http.NewRequest(tc.method, srv.URL+tc.path, strings.NewReader(body))
				require.NoError(t, err)
				resp, err = http.DefaultClient.Do(req)
				require.NoError(t, err)
				t.Cleanup(func() { _ = resp.Body.Close() })
			}
			assert.Equal(t, http.StatusBadRequest, resp.StatusCode)
		})
	}
}

// The repository id is the first parameter; the owner/repo path after it is
// the client's own, lowercased and without ".git", and only feeds hrefs.
func TestRepoIDAndHrefPathFromContext(t *testing.T) {
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	f.Get("/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects", func(c flamego.Context) {
		repoID, err := repoIDFromContext(c)
		require.NoError(t, err)
		writeAdminJSON(c, logx.NewNoopLogger(), map[string]any{"repoID": repoID, "hrefPath": hrefPathFromContext(c)})
	})
	srv := httptest.NewServer(f)
	defer srv.Close()

	resp, err := http.Get(srv.URL + "/internal/repos/12/Panda-Team/LFS-Demo-Repo.git/info/lfs/objects")
	require.NoError(t, err)
	defer func() { _ = resp.Body.Close() }()
	require.Equal(t, http.StatusOK, resp.StatusCode)

	var got struct {
		RepoID   int64  `json:"repoID"`
		HrefPath string `json:"hrefPath"`
	}
	require.NoError(t, json.NewDecoder(resp.Body).Decode(&got))
	assert.Equal(t, int64(12), got.RepoID)
	assert.Equal(t, "panda-team/lfs-demo-repo", got.HrefPath)
}

// The Rails backfill task (Lfsd::BackfillService) reads these answers by
// key: the GORM column names are the wire names too.
func TestRepoLinksAnswersUseSnakeCaseKeys(t *testing.T) {
	body, err := json.Marshal(adminRepoLinksResponse{
		LegacyColumn: true,
		LegacyLinks:  5,
		Unresolved:   []database.NameCount{{Name: "demo-team/lfs-demo-repo", Links: 5}},
		Repos:        []database.IDCount{{RepoID: 12, Links: 2}},
	})
	require.NoError(t, err)
	assert.JSONEq(t, `{
		"legacy_column": true,
		"legacy_links": 5,
		"unresolved": [{"repo_name": "demo-team/lfs-demo-repo", "links": 5}],
		"repos": [{"repo_id": 12, "links": 2}]
	}`, string(body))

	body, err = json.Marshal(adminBackfillResponse{Moved: 5, Duplicates: 1, Recounted: 3})
	require.NoError(t, err)
	assert.JSONEq(t, `{"moved": 5, "duplicates": 1, "recounted": 3, "unresolved": null}`, string(body))
}
