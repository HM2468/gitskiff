package main

import (
	"bytes"
	"encoding/json"
	"io"
	"mime"
	"net/http"
	"path"
	"strconv"
	"strings"
	"unicode"

	"github.com/cockroachdb/errors"
	"github.com/flamego/flamego"

	internalauth "gitskiff.dev/internalauth"
	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/storage"
)

const (
	adminListDefaultLimit = 25
	adminListMaxLimit     = 100
	// adminMissingMaxOIDs bounds one missing-objects request.
	adminMissingMaxOIDs = 1000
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

// serveAdminDownload lets the Rails LFS files page download an object after
// Rails has checked repository access. The internal signature keeps this
// endpoint unavailable to browsers and git-lfs clients directly. Rails may
// name the file with ?filename=: the answer is then an attachment saved
// under that name, so a browser does not fall back to the object key (the
// oid) — with a presigned object store the name is signed into the URL,
// since a redirect's own headers never reach the browser's download.
func serveAdminDownload(db *database.DB, backend storage.Backend) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		disposition := ""
		if name := c.Query("filename"); name != "" {
			disposition = attachmentDisposition(name, c.Param("oid"))
		}
		serveDownloadObject(c, logger.Scoped("admin-download"), db, backend, disposition)
	}
}

// attachmentDisposition builds the Content-Disposition of an admin download
// from the file name Rails asks for: its last path element, with control
// characters and quotes (which have no place in a header value) replaced,
// falling back to the oid when nothing is left. mime.FormatMediaType quotes
// the name, or encodes it as filename* when it is not ASCII.
func attachmentDisposition(name, oid string) string {
	name = path.Base(strings.TrimSpace(name))
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || r == '"' || r == '\\' {
			return '_'
		}
		return r
	}, name)
	name = strings.TrimSpace(name)
	if name == "" || name == "." || name == ".." {
		name = oid
	}
	return mime.FormatMediaType("attachment", map[string]string{"filename": name})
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
// GET /admin/repos/{rid}/objects?limit=&offset= with the repository's
// verified LFS objects, largest first.
func serveAdminRepoObjects(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		repoID, err := repoIDFromContext(c)
		if err != nil {
			http.Error(c.ResponseWriter(), "invalid repository id", http.StatusBadRequest)
			return
		}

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

		objects, total, totalSize, err := db.ListRepoObjects(ctx, repoID, limit, offset)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to list repo objects", "repoID", repoID, "error", err)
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

		writeAdminJSON(c, logger, out)
	}
}

type adminMissingRequest struct {
	OIDs []string `json:"oids"`
}

type adminMissingResponse struct {
	Missing []string `json:"missing"`
}

// serveAdminMissingObjects answers POST /admin/repos/{rid}/objects/missing
// with {"oids": [...]}: those without a verified object linked to the
// repository. Rails asks before accepting a push that adds LFS pointers.
func serveAdminMissingObjects(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		repoID, err := repoIDFromContext(c)
		if err != nil {
			http.Error(c.ResponseWriter(), "invalid repository id", http.StatusBadRequest)
			return
		}

		var req adminMissingRequest
		body := http.MaxBytesReader(c.ResponseWriter(), c.Request().Body().ReadCloser(), maxJSONRequestBytes)
		defer func() { _ = body.Close() }()
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			http.Error(c.ResponseWriter(), "invalid JSON body", http.StatusBadRequest)
			return
		}
		if len(req.OIDs) > adminMissingMaxOIDs {
			http.Error(c.ResponseWriter(), "too many oids", http.StatusBadRequest)
			return
		}
		for _, oid := range req.OIDs {
			if !oidPattern.MatchString(oid) {
				http.Error(c.ResponseWriter(), "invalid oid", http.StatusBadRequest)
				return
			}
		}

		existing, err := db.GetRepoObjectsByOIDs(ctx, repoID, req.OIDs)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to look up repo objects", "repoID", repoID, "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}

		out := adminMissingResponse{Missing: []string{}}
		for _, oid := range req.OIDs {
			if _, ok := existing[oid]; !ok {
				out.Missing = append(out.Missing, oid)
			}
		}
		writeAdminJSON(c, logger, out)
	}
}

// writeAdminJSON answers an /admin request with v as JSON.
func writeAdminJSON(c flamego.Context, logger *logx.Logger, v any) {
	c.ResponseWriter().Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(c.ResponseWriter()).Encode(v); err != nil {
		logger.ErrorContext(c.Request().Context(), "Failed to encode admin response", "error", err)
	}
}

// serveAdminUnlinkRepo answers DELETE /admin/repos/{rid}/links, sent when
// Rails deletes the repository: its links go, and the janitor then deletes
// the objects no other repository has. Links are keyed by repository id,
// so a repository created later under the same path starts with nothing.
func serveAdminUnlinkRepo(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		repoID, err := repoIDFromContext(c)
		if err != nil {
			http.Error(c.ResponseWriter(), "invalid repository id", http.StatusBadRequest)
			return
		}
		unlinked, err := db.UnlinkRepo(ctx, repoID)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to unlink repository", "repoID", repoID, "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}
		writeAdminJSON(c, logger, map[string]int64{"unlinked": unlinked})
	}
}

type adminRepoLinksResponse struct {
	LegacyColumn bool                 `json:"legacy_column"`
	LegacyLinks  int64                `json:"legacy_links"`
	Unresolved   []database.NameCount `json:"unresolved"`
	Repos        []database.IDCount   `json:"repos"`
}

// serveAdminRepoLinks answers GET /admin/repo-links with the state of the
// repository-id backfill: whether the legacy owner/repo column still
// exists, how many links are still keyed by it and under which names, and
// the link count of every repository id.
func serveAdminRepoLinks(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		legacyColumn, legacyLinks, unresolved, repos, err := db.LegacyRepoLinks(ctx)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to read repository links", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}
		if unresolved == nil {
			unresolved = []database.NameCount{}
		}
		if repos == nil {
			repos = []database.IDCount{}
		}
		writeAdminJSON(c, logger, adminRepoLinksResponse{
			LegacyColumn: legacyColumn,
			LegacyLinks:  legacyLinks,
			Unresolved:   unresolved,
			Repos:        repos,
		})
	}
}

type adminBackfillRequest struct {
	// Map is owner/repo path -> repository id for the legacy links to move.
	Map map[string]int64 `json:"map"`
}

type adminBackfillResponse struct {
	Moved      int64                `json:"moved"`
	Duplicates int64                `json:"duplicates"`
	Recounted  int64                `json:"recounted"`
	Unresolved []database.NameCount `json:"unresolved"`
	// Skipped and Reason are set when there was nothing to backfill.
	Skipped bool   `json:"skipped,omitempty"`
	Reason  string `json:"reason,omitempty"`
}

// serveAdminBackfill answers POST /admin/repo-links/backfill with
// {"map": {"owner/repo": rid}}: the legacy links of every name are moved
// onto their repository id in one transaction, and the names still without
// an id are reported. Without the legacy column there is nothing to do.
func serveAdminBackfill(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		var req adminBackfillRequest
		body := http.MaxBytesReader(c.ResponseWriter(), c.Request().Body().ReadCloser(), maxJSONRequestBytes)
		defer func() { _ = body.Close() }()
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			http.Error(c.ResponseWriter(), "invalid JSON body", http.StatusBadRequest)
			return
		}

		legacyColumn, _, _, _, err := db.LegacyRepoLinks(ctx)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to read repository links", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}
		if !legacyColumn {
			writeAdminJSON(c, logger, adminBackfillResponse{Skipped: true, Reason: "no legacy column"})
			return
		}

		result, err := db.BackfillRepoIDs(ctx, req.Map)
		if err != nil {
			if errors.Is(err, database.ErrInvalidRepoMapping) {
				http.Error(c.ResponseWriter(), err.Error(), http.StatusBadRequest)
				return
			}
			logger.ErrorContext(ctx, "Failed to backfill repository ids", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}

		_, _, unresolved, _, err := db.LegacyRepoLinks(ctx)
		if err != nil {
			logger.ErrorContext(ctx, "Failed to read repository links", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}
		if unresolved == nil {
			unresolved = []database.NameCount{}
		}
		writeAdminJSON(c, logger, adminBackfillResponse{
			Moved:      result.Moved,
			Duplicates: result.Duplicates,
			Recounted:  result.Recounted,
			Unresolved: unresolved,
		})
	}
}

type adminFinalizeResponse struct {
	Dropped bool   `json:"dropped"`
	// Remaining is the number of links still without a repository id, set
	// on the 409 that refuses to finalize.
	Remaining int64  `json:"remaining,omitempty"`
	// Reason is set when there was nothing to finalize.
	Reason string `json:"reason,omitempty"`
}

// serveAdminFinalize answers POST /admin/repo-links/finalize: once no
// link without a repository id remains, repo_id becomes NOT NULL and the
// legacy owner/repo column is dropped. While such links remain the answer
// is 409 with their count, so the column is never dropped half-way.
func serveAdminFinalize(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		ctx := c.Request().Context()

		dropped, remaining, err := db.FinalizeRepoIDs(ctx)
		switch {
		case errors.Is(err, database.ErrLegacyLinksRemain):
			logger.WarnContext(ctx, "Refused to finalize repository ids: links without an id remain", "remaining", remaining)
			c.ResponseWriter().Header().Set("Content-Type", "application/json")
			c.ResponseWriter().WriteHeader(http.StatusConflict)
			_ = json.NewEncoder(c.ResponseWriter()).Encode(adminFinalizeResponse{Remaining: remaining})
		case err != nil:
			logger.ErrorContext(ctx, "Failed to finalize repository ids", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
		case !dropped:
			writeAdminJSON(c, logger, adminFinalizeResponse{Reason: "no legacy column"})
		default:
			writeAdminJSON(c, logger, adminFinalizeResponse{Dropped: true})
		}
	}
}
