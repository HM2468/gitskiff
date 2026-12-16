package main

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/flamego/flamego"
	"github.com/johannesboyne/gofakes3"
	"github.com/johannesboyne/gofakes3/backend/s3mem"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/storage"
	"gitskiff.dev/lfsd/internal/transfer"
)

// newBackendWithoutBucket points a presigning backend at an object store
// that never got the bucket, like an operator who has not provisioned it.
func newBackendWithoutBucket(t *testing.T) storage.Presigner {
	t.Helper()

	srv := httptest.NewServer(gofakes3.New(s3mem.New()).Server())
	t.Cleanup(srv.Close)

	backend, err := storage.NewS3PresignBackend("s3://", "never-created", "test", "test", srv.URL, "auto", true)
	require.NoError(t, err)
	return backend
}

// A bucket nobody created is the server's configuration problem, not a fault
// of the request: the client gets it said plainly, never as "internal error".
func TestMissingBucketIsReported(t *testing.T) {
	oid := strings.Repeat("a", 64)

	t.Run("SSH transfer verify-object", func(t *testing.T) {
		store := &transferStore{backend: newBackendWithoutBucket(t), repoID: 12, logger: logx.NewNoopLogger()}
		err := store.Verify(t.Context(), oid, 5)

		var e *transfer.Error
		require.ErrorAs(t, err, &e)
		assert.Equal(t, http.StatusInternalServerError, e.Status)
		assert.Equal(t, bucketMissingMessage, e.Message)
	})

	t.Run("HTTP verify", func(t *testing.T) {
		f := flamego.New()
		f.Map(logx.NewNoopLogger())
		f.Post("/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects/verify", serveVerify(nil, newBackendWithoutBucket(t)))
		srv := httptest.NewServer(f)
		defer srv.Close()

		resp, err := http.Post(srv.URL+"/internal/repos/1/owner/repo/info/lfs/objects/verify", "application/json",
			strings.NewReader(`{"oid":"`+oid+`","size":5}`))
		require.NoError(t, err)
		defer func() { _ = resp.Body.Close() }()
		assert.Equal(t, http.StatusInternalServerError, resp.StatusCode)

		var body map[string]string
		require.NoError(t, json.NewDecoder(resp.Body).Decode(&body))
		assert.Equal(t, bucketMissingMessage, body["message"])
	})
}

func TestCheckStorage(t *testing.T) {
	newLogger := func() (*logx.Logger, *bytes.Buffer) {
		var buf bytes.Buffer
		return logx.New(slog.NewTextHandler(&buf, nil)), &buf
	}

	t.Run("bucket exists", func(t *testing.T) {
		mem := s3mem.New()
		require.NoError(t, mem.CreateBucket("lfs-objects"))
		srv := httptest.NewServer(gofakes3.New(mem).Server())
		defer srv.Close()

		backend, err := storage.NewS3PresignBackend("s3://", "lfs-objects", "test", "test", srv.URL, "auto", true)
		require.NoError(t, err)

		logger, buf := newLogger()
		checkStorage(t.Context(), logger, backend)
		assert.Contains(t, buf.String(), "Storage bucket ready")
	})

	t.Run("bucket missing is logged once, without retrying", func(t *testing.T) {
		logger, buf := newLogger()
		checkStorage(t.Context(), logger, newBackendWithoutBucket(t))
		out := buf.String()
		assert.Contains(t, out, "Storage bucket check failed")
		assert.Contains(t, out, "never-created")
		assert.Equal(t, 1, strings.Count(out, "Storage bucket check failed"))
	})

	t.Run("backend without a bucket to check", func(t *testing.T) {
		logger, buf := newLogger()
		checkStorage(t.Context(), logger, nil)
		assert.Empty(t, buf.String())
	})
}
