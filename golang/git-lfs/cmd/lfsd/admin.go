package main

import (
	"crypto/subtle"
	"encoding/json"
	"net/http"
	"strconv"

	"github.com/flamego/flamego"

	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/storage"
)

const (
	adminListDefaultLimit = 25
	adminListMaxLimit     = 100
)

// requireInternalToken guards the /admin endpoints, which are called by the
// gitskiff Rails app (repo settings pages) rather than by git-lfs clients.
func requireInternalToken(internalToken string) flamego.Handler {
	return func(c flamego.Context) {
		got := c.Request().Header.Get("X-Internal-Token")
		if subtle.ConstantTimeCompare([]byte(got), []byte(internalToken)) != 1 {
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusUnauthorized), http.StatusUnauthorized)
			return
		}
	}
}

// serveAdminDownload lets the Rails settings UI download an object after
// Rails has checked repository-admin access. The shared internal token keeps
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
