package main

import (
	"context"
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
