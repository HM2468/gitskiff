package main

import (
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"net/http"
	"regexp"
	"slices"
	"strconv"

	"github.com/cockroachdb/errors"
	"github.com/flamego/flamego"

	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/iox"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/ptrx"
	"gitskiff.dev/lfsd/internal/storage"
)

// oidPattern matches the SHA-256 hex digest format used as the LFS object ID:
// exactly 64 lowercase hex characters.
var oidPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

const (
	operationUpload   = "upload"
	operationDownload = "download"
	transferBasic     = "basic"
	mediaTypeLFS      = "application/vnd.git-lfs+json"

	// maxJSONRequestBytes caps JSON request bodies (batch, verify) to prevent
	// authorized callers from exhausting memory with oversized payloads.
	maxJSONRequestBytes = 10 << 20

	// bucketMissingMessage is what clients are told when the storage bucket
	// does not exist. It is a configuration problem of the server, not of
	// the request, so it is reported plainly instead of as "internal error";
	// the bucket and endpoint stay in the server log.
	bucketMissingMessage = "object storage bucket does not exist"
)

type batchRequest struct {
	Operation string        `json:"operation"`
	Transfers []string      `json:"transfers,omitempty"`
	Objects   []batchObject `json:"objects"`
}

type batchObject struct {
	OID  string `json:"oid"`
	Size int64  `json:"size"`
}

type batchResponse struct {
	Transfer string                `json:"transfer"`
	Objects  []batchResponseObject `json:"objects"`
}

type batchResponseObject struct {
	OID           string                 `json:"oid"`
	Size          int64                  `json:"size"`
	Authenticated bool                   `json:"authenticated,omitempty"`
	Actions       map[string]batchAction `json:"actions,omitempty"`
	Error         *batchObjectError      `json:"error,omitempty"`
}

type batchAction struct {
	Href   string            `json:"href"`
	Header map[string]string `json:"header,omitempty"`
}

type batchObjectError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type verifyRequest struct {
	OID  string `json:"oid"`
	Size int64  `json:"size"`
}

func serveBatch(db *database.DB, externalURL string, maxObjectSize int64) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		logger = logger.Scoped("batch")
		ctx := c.Request().Context()

		body := http.MaxBytesReader(c.ResponseWriter(), c.Request().Body().ReadCloser(), maxJSONRequestBytes)
		defer func() { _ = body.Close() }()

		var req batchRequest
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, fmt.Sprintf("invalid JSON body: %v", err))
			return
		}

		switch req.Operation {
		case operationUpload, operationDownload:
			// http-gate already authorized the operation against Rails.
		default:
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, `operation must be "upload" or "download"`)
			return
		}

		if len(req.Transfers) > 0 && !slices.Contains(req.Transfers, transferBasic) {
			writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, `only "basic" transfer is supported`)
			return
		}

		for _, o := range req.Objects {
			if !oidPattern.MatchString(o.OID) {
				writeLFSError(c.ResponseWriter(), http.StatusBadRequest, fmt.Sprintf("invalid oid %q", o.OID))
				return
			}
		}

		repoID, err := repoIDFromContext(c)
		if err != nil {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid repository id")
			return
		}
		hrefPath := hrefPathFromContext(c)

		var authHeader map[string]string
		if authz := c.Request().Header.Get("Authorization"); authz != "" {
			authHeader = map[string]string{"Authorization": authz}
		}

		oids := make([]string, len(req.Objects))
		for i, o := range req.Objects {
			oids[i] = o.OID
		}

		var existing map[string]database.Object
		switch req.Operation {
		case operationDownload:
			existing, err = db.GetRepoObjectsByOIDs(ctx, repoID, oids)
		case operationUpload:
			existing, err = db.GetObjectsByOIDs(ctx, oids)
		}
		if err != nil {
			logger.ErrorContext(ctx, "Failed to look up objects", "error", err)
			writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, "failed to process batch")
			return
		}

		out := batchResponse{
			Transfer: transferBasic,
			Objects:  make([]batchResponseObject, 0, len(req.Objects)),
		}
		for _, in := range req.Objects {
			obj, ok := existing[in.OID]
			respObj := batchResponseObject{OID: in.OID, Size: in.Size, Authenticated: true}

			switch req.Operation {
			case operationDownload:
				switch {
				case !ok:
					respObj.Error = &batchObjectError{Code: http.StatusNotFound, Message: "object does not exist"}
				case ptrx.Deref(obj.Size, -1) != in.Size:
					respObj.Error = &batchObjectError{Code: http.StatusUnprocessableEntity, Message: "OID exists with different size"}
				default:
					respObj.Actions = map[string]batchAction{
						"download": {Href: objectHref(externalURL, hrefPath, in.OID), Header: authHeader},
					}
				}
			case operationUpload:
				switch {
				case maxObjectSize > 0 && in.Size > maxObjectSize:
					respObj.Error = &batchObjectError{
						Code:    http.StatusRequestEntityTooLarge,
						Message: fmt.Sprintf("object size %d exceeds limit %d", in.Size, maxObjectSize),
					}
				case ok && ptrx.Deref(obj.Size, -1) == in.Size:
					// Cross-repo dedup: object is verified globally, ensure
					// the calling repo is linked so future downloads succeed.
					// COALESCE in LinkObject's upsert preserves the existing
					// object_uri, so the placeholder is never written.
					if _, err := db.LinkObject(ctx, repoID, in.OID, in.Size, "ignored"); err != nil {
						logger.ErrorContext(ctx, "Failed to link repo to existing object", "oid", in.OID, "error", err)
						respObj.Error = &batchObjectError{Code: http.StatusInternalServerError, Message: "failed to link object to repo"}
					}
				case ok && ptrx.Deref(obj.Size, -1) != in.Size:
					respObj.Error = &batchObjectError{Code: http.StatusConflict, Message: "OID exists with different size"}
				default:
					rawOID, err := hex.DecodeString(in.OID)
					if err != nil {
						respObj.Error = &batchObjectError{Code: http.StatusBadRequest, Message: fmt.Sprintf("invalid oid %q", in.OID)}
						break
					}
					uploadHeader := make(map[string]string, len(authHeader)+1)
					maps.Copy(uploadHeader, authHeader)
					uploadHeader["x-amz-checksum-sha256"] = base64.StdEncoding.EncodeToString(rawOID)
					respObj.Actions = map[string]batchAction{
						"upload": {Href: objectHref(externalURL, hrefPath, in.OID), Header: uploadHeader},
						"verify": {Href: verifyHref(externalURL, hrefPath), Header: authHeader},
					}
				}
			}
			out.Objects = append(out.Objects, respObj)
		}

		c.ResponseWriter().Header().Set("Content-Type", mediaTypeLFS)
		if err := json.NewEncoder(c.ResponseWriter()).Encode(out); err != nil {
			logger.ErrorContext(ctx, "Failed to encode batch response", "error", err)
		}
	}
}

func serveUpload(db *database.DB, backend storage.Backend, maxObjectSize int64) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		logger = logger.Scoped("upload")
		ctx := c.Request().Context()

		oid := c.Param("oid")
		if !oidPattern.MatchString(oid) {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid oid")
			return
		}

		size := c.Request().ContentLength
		if size < 0 {
			writeLFSError(c.ResponseWriter(), http.StatusLengthRequired, "Content-Length is required")
			return
		}
		if maxObjectSize > 0 && size > maxObjectSize {
			writeLFSError(c.ResponseWriter(), http.StatusRequestEntityTooLarge, fmt.Sprintf("object size %d exceeds limit %d", size, maxObjectSize))
			return
		}

		repoID, err := repoIDFromContext(c)
		if err != nil {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid repository id")
			return
		}

		switch b := backend.(type) {
		case storage.Proxier:
			serveUploadProxy(c, logger, db, b, oid, size, repoID)
		case storage.Presigner:
			serveUploadPresign(c, logger, db, b, oid, size)
		default:
			logger.ErrorContext(ctx, "Storage backend does not implement a known transfer mode", "type", fmt.Sprintf("%T", backend))
			writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		}
	}
}

func serveUploadProxy(c flamego.Context, logger *logx.Logger, db *database.DB, backend storage.Proxier, oid string, size, repoID int64) {
	ctx := c.Request().Context()

	body := c.Request().Body().ReadCloser()
	defer func() { _ = body.Close() }()

	reader := iox.NewSHA256Reader(iox.NewExactSizeReader(body, size), oid)

	uri, err := backend.Put(ctx, oid, reader)
	if err != nil {
		var sizeErr *iox.SizeMismatchError
		var hashErr *iox.SHA256MismatchError
		switch {
		case errors.As(err, &sizeErr):
			writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, sizeErr.Error())
		case errors.As(err, &hashErr):
			writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, hashErr.Error())
		default:
			logger.ErrorContext(ctx, "Failed to store object", "oid", oid, "error", err)
			writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		}
		return
	}

	storedURI, err := db.LinkObject(ctx, repoID, oid, size, uri)
	if err != nil {
		logger.ErrorContext(ctx, "Failed to link object", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	if storedURI != uri {
		if delErr := backend.Delete(ctx, uri); delErr != nil {
			logger.ErrorContext(ctx, "Failed to delete orphan object", "uri", uri, "error", delErr)
		}
	}

	c.ResponseWriter().WriteHeader(http.StatusNoContent)
}

func serveUploadPresign(c flamego.Context, logger *logx.Logger, db *database.DB, backend storage.Presigner, oid string, size int64) {
	ctx := c.Request().Context()

	existing, err := db.GetObjectByOID(ctx, oid)
	if err != nil && !errors.Is(err, database.ErrObjectNotFound) {
		logger.ErrorContext(ctx, "Failed to look up object", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	if existing != nil && existing.VerifiedAt != nil {
		c.ResponseWriter().WriteHeader(http.StatusOK)
		return
	}

	if err = db.InsertPendingObject(ctx, oid); err != nil {
		logger.ErrorContext(ctx, "Failed to insert pending object", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}

	url, headers, err := backend.PresignPut(ctx, oid, size)
	if err != nil {
		logger.ErrorContext(ctx, "Failed to presign upload", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}

	w := c.ResponseWriter()
	for k, v := range headers {
		w.Header().Set(k, v)
	}
	w.Header().Set("Location", url)
	w.WriteHeader(http.StatusTemporaryRedirect)
}

func serveDownload(db *database.DB, backend storage.Backend) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		logger = logger.Scoped("download")
		serveDownloadObject(c, logger, db, backend, "")
	}
}

// serveDownloadObject answers an object download: a Proxier backend streams
// the body, a Presigner backend answers 307 with a presigned URL.
// contentDisposition, when not empty, is the Content-Disposition of the
// answer — the admin download names the file a browser saves, while the
// LFS Batch API passes none because a git-lfs client only reads the body.
func serveDownloadObject(c flamego.Context, logger *logx.Logger, db *database.DB, backend storage.Backend, contentDisposition string) {
	ctx := c.Request().Context()

	oid := c.Param("oid")
	if !oidPattern.MatchString(oid) {
		writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid oid")
		return
	}

	repoID, err := repoIDFromContext(c)
	if err != nil {
		writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid repository id")
		return
	}
	object, err := db.GetRepoObjectByOID(ctx, repoID, oid)
	if err != nil {
		if errors.Is(err, database.ErrObjectNotFound) {
			writeLFSError(c.ResponseWriter(), http.StatusNotFound, "object does not exist")
			return
		}
		logger.ErrorContext(ctx, "Failed to look up object", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	// GetRepoObjectByOID filters verified rows, so Size and ObjectURI are
	// guaranteed non-nil here by the schema CHECK.
	objectURI := ptrx.Deref(object.ObjectURI, "")
	objectSize := ptrx.Deref(object.Size, -1)
	if objectURI == "" || objectSize < 0 {
		logger.ErrorContext(ctx, "Verified object has nil size or uri (schema violation)", "oid", oid)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}

	switch b := backend.(type) {
	case storage.Proxier:
		serveDownloadProxy(c, logger, b, oid, objectURI, objectSize, contentDisposition)
	case storage.Presigner:
		serveDownloadPresign(c, logger, b, oid, objectURI, contentDisposition)
	default:
		logger.ErrorContext(ctx, "Storage backend does not implement a known transfer mode", "type", fmt.Sprintf("%T", backend))
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
	}
}

func serveDownloadProxy(c flamego.Context, logger *logx.Logger, backend storage.Proxier, oid, uri string, size int64, contentDisposition string) {
	ctx := c.Request().Context()

	rc, err := backend.Open(ctx, uri)
	if err != nil {
		if errors.Is(err, storage.ErrNotFound) {
			logger.ErrorContext(ctx, "DB row exists but storage object is missing", "oid", oid, "uri", uri)
		} else {
			logger.ErrorContext(ctx, "Failed to open object", "oid", oid, "error", err)
		}
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	defer func() { _ = rc.Close() }()

	w := c.ResponseWriter()
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	if contentDisposition != "" {
		w.Header().Set("Content-Disposition", contentDisposition)
	}
	w.WriteHeader(http.StatusOK)
	if _, err = io.Copy(w, rc); err != nil {
		logger.ErrorContext(ctx, "Failed to stream object", "oid", oid, "error", err)
	}
}

func serveDownloadPresign(c flamego.Context, logger *logx.Logger, backend storage.Presigner, oid, uri, contentDisposition string) {
	ctx := c.Request().Context()

	var (
		url string
		err error
	)
	if contentDisposition != "" {
		url, err = backend.PresignGetAttachment(ctx, uri, contentDisposition)
	} else {
		url, err = backend.PresignGet(ctx, uri)
	}
	if err != nil {
		logger.ErrorContext(ctx, "Failed to presign download", "oid", oid, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}

	w := c.ResponseWriter()
	w.Header().Set("Location", url)
	w.WriteHeader(http.StatusTemporaryRedirect)
}

func serveVerify(db *database.DB, backend storage.Backend) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		logger = logger.Scoped("verify")
		ctx := c.Request().Context()

		body := http.MaxBytesReader(c.ResponseWriter(), c.Request().Body().ReadCloser(), maxJSONRequestBytes)
		defer func() { _ = body.Close() }()

		var req verifyRequest
		if err := json.NewDecoder(body).Decode(&req); err != nil {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, fmt.Sprintf("invalid JSON body: %v", err))
			return
		}
		if !oidPattern.MatchString(req.OID) {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid oid")
			return
		}

		repoID, err := repoIDFromContext(c)
		if err != nil {
			writeLFSError(c.ResponseWriter(), http.StatusBadRequest, "invalid repository id")
			return
		}

		switch b := backend.(type) {
		case storage.Proxier:
			serveVerifyProxy(c, logger, db, req, repoID)
		case storage.Presigner:
			serveVerifyPresign(c, logger, db, b, req, repoID)
		default:
			logger.ErrorContext(ctx, "Storage backend does not implement a known transfer mode", "type", fmt.Sprintf("%T", backend))
			writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		}
	}
}

func serveVerifyProxy(c flamego.Context, logger *logx.Logger, db *database.DB, req verifyRequest, repoID int64) {
	ctx := c.Request().Context()

	object, err := db.GetRepoObjectByOID(ctx, repoID, req.OID)
	if err != nil {
		if errors.Is(err, database.ErrObjectNotFound) {
			writeLFSError(c.ResponseWriter(), http.StatusNotFound, "object does not exist")
			return
		}
		logger.ErrorContext(ctx, "Failed to look up object", "oid", req.OID, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	if ptrx.Deref(object.Size, -1) != req.Size {
		writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, "size mismatch")
		return
	}

	c.ResponseWriter().WriteHeader(http.StatusNoContent)
}

func serveVerifyPresign(c flamego.Context, logger *logx.Logger, db *database.DB, backend storage.Presigner, req verifyRequest, repoID int64) {
	ctx := c.Request().Context()

	uri := backend.URI(req.OID)
	headSize, err := backend.Head(ctx, uri)
	if err != nil {
		if errors.Is(err, storage.ErrBucketNotFound) {
			logger.ErrorContext(ctx, "Object storage bucket does not exist", "error", err)
			writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, bucketMissingMessage)
			return
		}
		if errors.Is(err, storage.ErrNotFound) {
			writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, "object does not exist in storage")
			return
		}
		logger.ErrorContext(ctx, "Failed to head object", "oid", req.OID, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	// R2's signed Content-Length should make this impossible, but treat any
	// mismatch as a hard error rather than trusting either side.
	if headSize != req.Size {
		writeLFSError(c.ResponseWriter(), http.StatusUnprocessableEntity, "size mismatch")
		return
	}

	storedURI, err := db.VerifyObject(ctx, repoID, req.OID, req.Size, uri)
	if err != nil {
		logger.ErrorContext(ctx, "Failed to mark object verified", "oid", req.OID, "error", err)
		writeLFSError(c.ResponseWriter(), http.StatusInternalServerError, http.StatusText(http.StatusInternalServerError))
		return
	}
	if storedURI != uri {
		if delErr := backend.Delete(ctx, uri); delErr != nil {
			logger.ErrorContext(ctx, "Failed to delete orphan object", "uri", uri, "error", delErr)
		}
	}

	c.ResponseWriter().WriteHeader(http.StatusNoContent)
}

// objectHref and verifyHref build the hrefs of a batch response from the
// client's own owner/repo path (hrefPath): the client resolves them against
// its remote, and http-gate authorizes that request as a fresh one.
func objectHref(externalURL, hrefPath, oid string) string {
	return fmt.Sprintf("%s/%s/info/lfs/objects/%s", externalURL, hrefPath, oid)
}

func verifyHref(externalURL, hrefPath string) string {
	return fmt.Sprintf("%s/%s/info/lfs/objects/verify", externalURL, hrefPath)
}

// writeLFSError writes an error response in the format required by the LFS
// Batch API spec: a JSON body of {"message": "..."} with the
// application/vnd.git-lfs+json content type. All LFS endpoints (batch, upload,
// download, verify) must use this helper instead of http.Error so clients get a parseable body and the right
// content type on every error.
func writeLFSError(w http.ResponseWriter, code int, msg string) {
	w.Header().Set("Content-Type", mediaTypeLFS)
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(map[string]string{"message": msg})
}
