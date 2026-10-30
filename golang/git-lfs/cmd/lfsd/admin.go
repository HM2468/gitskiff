package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"strconv"

	"github.com/flamego/flamego"

	internalauth "gitskiff.dev/internalauth"
	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/storage"
)

const (
	adminListDefaultLimit = 25
	adminListMaxLimit     = 100
)

// requireInternalSignature guards every lfsd endpoint except /healthz:
// the /admin endpoints called by the gitskiff Rails app, the /internal
// transfer endpoint called by ssh-gate, and the LFS batch/verify endpoints
// proxied by http-gate. Clients never reach lfsd directly; the gates
// authorize them and sign the forwarded request. It validates the
// shared-secret HMAC signature (X-Internal-* headers) the same way Rails'
// Api::V1::Internal::BaseController#require_internal_signature! validates
// inbound requests, using internalauth.VerifyRequest against store for
// replay protection. The signature covers the request body.
func requireInternalSignature(secret string, store internalauth.NonceStore) flamego.Handler {
	return verifyInternalSignature(secret, store, true)
}

// requireInternalSignatureNoBody is requireInternalSignature for the object
// upload/download endpoints: the signature covers an empty body so a large
// object is streamed rather than buffered for hashing. The object's
// integrity is still enforced by its oid (SHA-256) and size.
func requireInternalSignatureNoBody(secret string, store internalauth.NonceStore) flamego.Handler {
	return verifyInternalSignature(secret, store, false)
}

func verifyInternalSignature(secret string, store internalauth.NonceStore, signedBody bool) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		req := c.Request().Request

		var body []byte
		if signedBody {
			var err error
			body, err = io.ReadAll(req.Body)
			if err != nil {
				http.Error(c.ResponseWriter(), http.StatusText(http.StatusBadRequest), http.StatusBadRequest)
				return
			}
			req.Body = io.NopCloser(bytes.NewReader(body)) // restore for downstream handlers
		}

		err := internalauth.VerifyRequest(req.Context(), store, secret,
			req.Method, req.URL.RequestURI(),
			req.Header.Get(internalauth.HeaderTimestamp),
			req.Header.Get(internalauth.HeaderNonce),
			req.Header.Get(internalauth.HeaderSignature),
			body,
		)
		if err != nil {
			logger.WarnContext(req.Context(), "Rejected unsigned/invalid internal request", "path", req.URL.Path, "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusUnauthorized), http.StatusUnauthorized)
			return
		}
	}
}

// serveAdminDownload lets the Rails settings UI download an object after
// Rails has checked repository-admin access. The internal signature keeps
// this endpoint unavailable to browsers and git-lfs clients directly.
func serveAdminDownload(db *database.DB, backend storage.Backend) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		serveDownloadObject(c, logger.Scoped("admin-download"), db, backend)
	}
}

type adminListResponse struct {
	Total     int64               `json:"total"`
	TotalSize int64               `json:"total_size"`
	Objects   []adminListedObject `json:"objects"`
}

type adminListedObject struct {
	OID       string `json:"oid"`
	Size      int64  `json:"size"`
	CreatedAt string `json:"created_at"`
}

// serveAdminRepoObjects answers
// GET /admin/repos/{owner}/{repo}/objects?limit=&offset= with the repo's
// verified LFS objects, largest first.
func serveAdminRepoObjects(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		limit, err := strconv.Atoi(c.Query("limit"))
		if err != nil || limit <= 0 {
			limit = adminListDefaultLimit
		}
		if limit > adminListMaxLimit {
			limit = adminListMaxLimit
		}
		offset, err := strconv.Atoi(c.Query("offset"))
		if err != nil || offset < 0 {
			offset = 0
		}

		repo := repoNameFromContext(c)
		objects, total, totalSize, err := db.ListRepoObjects(ctx, repo, limit, offset)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to list repo objects", "repo", repo, "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}

		out := adminListResponse{
			Total:     total,
			TotalSize: totalSize,
			Objects:   make([]adminListedObject, 0, len(objects)),
		}
		for _, o := range objects {
			size := int64(0)
			if o.Size != nil {
				size = *o.Size
			}
			createdAt := o.CreatedAt.UTC().Format("2006-01-02T15:04:05Z")
			out.Objects = append(out.Objects, adminListedObject{
				OID:       o.OID,
				Size:      size,
				CreatedAt: createdAt,
			})
		}

		c.ResponseWriter().Header().Set("Content-Type", "application/json")
		if err := json.NewEncoder(c.ResponseWriter()).Encode(out); err != nil {
			logger.ErrorContext(ctx, "Failed to encode admin list response", "error", err)
		}
	}
}
