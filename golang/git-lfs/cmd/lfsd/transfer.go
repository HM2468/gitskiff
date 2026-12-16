package main

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"

	"github.com/cockroachdb/errors"
	"github.com/flamego/flamego"

	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/iox"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/ptrx"
	"gitskiff.dev/lfsd/internal/storage"
	"gitskiff.dev/lfsd/internal/transfer"
)

// upgradeProtocol is the Upgrade token ssh-gate requests to turn the HTTP
// connection into a raw git-lfs-transfer stream.
const upgradeProtocol = "git-lfs-transfer"

// serveTransfer answers GET /internal/transfer/{rid}?operation= from
// ssh-gate. ssh-gate has already authorized the SSH user for the operation
// (push_code for upload, download_code for download) against Rails, put
// the repository id of that answer into the path and signed the request
// with the internal token; lfsd then switches the connection to the
// git-lfs-transfer protocol and ssh-gate pipes the SSH channel through.
func serveTransfer(db *database.DB, backend storage.Backend, maxObjectSize int64) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		logger = logger.Scoped("transfer")
		req := c.Request().Request
		w := c.ResponseWriter()

		op := transfer.Operation(c.Query("operation"))
		if op != transfer.OperationUpload && op != transfer.OperationDownload {
			http.Error(w, `operation must be "upload" or "download"`, http.StatusBadRequest)
			return
		}
		repoID, err := repoIDFromContext(c)
		if err != nil {
			http.Error(w, "invalid repository id", http.StatusBadRequest)
			return
		}
		if !strings.EqualFold(req.Header.Get("Upgrade"), upgradeProtocol) {
			http.Error(w, "Upgrade: "+upgradeProtocol+" required", http.StatusUpgradeRequired)
			return
		}
		hijacker, ok := w.(http.Hijacker)
		if !ok {
			logger.ErrorContext(req.Context(), "Response writer cannot be hijacked")
			http.Error(w, http.StatusText(http.StatusInternalServerError), http.StatusInternalServerError)
			return
		}
		conn, rw, err := hijacker.Hijack()
		if err != nil {
			logger.ErrorContext(req.Context(), "Failed to hijack connection", "error", err)
			return
		}
		defer func() { _ = conn.Close() }()

		if _, err := fmt.Fprintf(rw, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: %s\r\n\r\n", upgradeProtocol); err != nil {
			return
		}
		if err := rw.Flush(); err != nil {
			return
		}

		store := &transferStore{db: db, backend: backend, maxObjectSize: maxObjectSize, repoID: repoID, logger: logger}
		// The hijacked request context is never canceled by the server, so
		// the session runs until the client quits or the stream breaks.
		// Reads go through rw.Reader, which may already hold buffered client
		// bytes; writes go straight to conn, since Serve buffers and flushes
		// on its own and rw.Writer would hold them back.
		stream := struct {
			io.Reader
			io.Writer
		}{rw.Reader, conn}
		if err := transfer.Serve(req.Context(), logger, stream, op, store); err != nil {
			logger.WarnContext(req.Context(), "Transfer session ended with error", "repoID", repoID, "operation", op, "error", err)
		}
	}
}

// transferStore applies the same object rules as the HTTP batch API
// (lfs.go) for one repository, the gitskiff repos.id ssh-gate authorized.
// With a presigning backend lfsd moves the bytes to and from object
// storage itself, since SSH clients only talk to lfsd.
type transferStore struct {
	db            *database.DB
	backend       storage.Backend
	maxObjectSize int64
	repoID        int64
	logger        *logx.Logger
}

func (s *transferStore) Batch(ctx context.Context, op transfer.Operation, objects []transfer.Object) ([]transfer.Action, error) {
	oids := make([]string, len(objects))
	for i, o := range objects {
		oids[i] = o.OID
	}

	actions := make([]transfer.Action, len(objects))
	if op == transfer.OperationDownload {
		existing, err := s.db.GetRepoObjectsByOIDs(ctx, s.repoID, oids)
		if err != nil {
			return nil, errors.Wrap(err, "look up objects")
		}
		for i, o := range objects {
			obj, ok := existing[o.OID]
			switch {
			case !ok:
				return nil, transfer.NewError(http.StatusNotFound, "object %s does not exist", o.OID)
			case ptrx.Deref(obj.Size, -1) != o.Size:
				return nil, transfer.NewError(http.StatusUnprocessableEntity, "object %s exists with different size", o.OID)
			default:
				actions[i] = transfer.ActionDownload
			}
		}
		return actions, nil
	}

	existing, err := s.db.GetObjectsByOIDs(ctx, oids)
	if err != nil {
		return nil, errors.Wrap(err, "look up objects")
	}
	for i, o := range objects {
		obj, ok := existing[o.OID]
		switch {
		case s.maxObjectSize > 0 && o.Size > s.maxObjectSize:
			return nil, transfer.NewError(http.StatusRequestEntityTooLarge, "object %s size %d exceeds limit %d", o.OID, o.Size, s.maxObjectSize)
		case ok && ptrx.Deref(obj.Size, -1) == o.Size:
			// Cross-repo dedup, see serveBatch
			if _, err := s.db.LinkObject(ctx, s.repoID, o.OID, o.Size, "ignored"); err != nil {
				return nil, errors.Wrapf(err, "link object %s", o.OID)
			}
			actions[i] = transfer.ActionNoop
		case ok:
			return nil, transfer.NewError(http.StatusConflict, "object %s exists with different size", o.OID)
		default:
			actions[i] = transfer.ActionUpload
		}
	}
	return actions, nil
}

func (s *transferStore) Put(ctx context.Context, oid string, size int64, r io.Reader) error {
	if s.maxObjectSize > 0 && size > s.maxObjectSize {
		return transfer.NewError(http.StatusRequestEntityTooLarge, "object size %d exceeds limit %d", size, s.maxObjectSize)
	}
	reader := iox.NewSHA256Reader(iox.NewExactSizeReader(r, size), oid)

	var err error
	switch b := s.backend.(type) {
	case storage.Proxier:
		err = s.putProxy(ctx, b, oid, size, reader)
	case storage.Presigner:
		err = s.putPresign(ctx, b, oid, size, reader)
	default:
		err = errors.Newf("storage backend %T does not implement a known transfer mode", s.backend)
	}

	var sizeErr *iox.SizeMismatchError
	var hashErr *iox.SHA256MismatchError
	switch {
	case errors.As(err, &sizeErr):
		return transfer.NewError(http.StatusUnprocessableEntity, "%s", sizeErr.Error())
	case errors.As(err, &hashErr):
		return transfer.NewError(http.StatusUnprocessableEntity, "%s", hashErr.Error())
	case errors.Is(err, storage.ErrBucketNotFound):
		return s.bucketMissing(ctx, err)
	}
	return err
}

// bucketMissing logs the storage error and returns what the client is told:
// a bucket nobody created is a configuration problem of the server, not a
// fault of the request, so instead of "internal error" it gets a plain
// message, with the 500 that it is.
func (s *transferStore) bucketMissing(ctx context.Context, err error) error {
	s.logger.ErrorContext(ctx, "Object storage bucket does not exist", "error", err)
	return transfer.NewError(http.StatusInternalServerError, bucketMissingMessage)
}

func (s *transferStore) putProxy(ctx context.Context, backend storage.Proxier, oid string, size int64, r io.Reader) error {
	uri, err := backend.Put(ctx, oid, r)
	if err != nil {
		return errors.Wrap(err, "store object")
	}
	storedURI, err := s.db.LinkObject(ctx, s.repoID, oid, size, uri)
	if err != nil {
		return errors.Wrap(err, "link object")
	}
	if storedURI != uri {
		if delErr := backend.Delete(ctx, uri); delErr != nil {
			s.logger.ErrorContext(ctx, "Failed to delete orphan object", "uri", uri, "error", delErr)
		}
	}
	return nil
}

// putPresign PUTs the object to the presigned URL; object storage enforces
// the signed size and checksum. verify-object then marks it verified.
func (s *transferStore) putPresign(ctx context.Context, backend storage.Presigner, oid string, size int64, r io.Reader) error {
	existing, err := s.db.GetObjectByOID(ctx, oid)
	if err != nil && !errors.Is(err, database.ErrObjectNotFound) {
		return errors.Wrap(err, "look up object")
	}
	if existing != nil && existing.VerifiedAt != nil {
		return nil
	}
	if err := s.db.InsertPendingObject(ctx, oid); err != nil {
		return errors.Wrap(err, "insert pending object")
	}

	url, headers, err := backend.PresignPut(ctx, oid, size)
	if err != nil {
		return errors.Wrap(err, "presign upload")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPut, url, r)
	if err != nil {
		return errors.Wrap(err, "build upload request")
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	req.ContentLength = size
	if size == 0 {
		req.Body = http.NoBody
	}

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return errors.Wrap(err, "upload object")
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode/100 != 2 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
		return storage.ResponseError("upload object", resp.StatusCode, body)
	}
	return nil
}

func (s *transferStore) Verify(ctx context.Context, oid string, size int64) error {
	switch b := s.backend.(type) {
	case storage.Proxier:
		object, err := s.db.GetRepoObjectByOID(ctx, s.repoID, oid)
		if errors.Is(err, database.ErrObjectNotFound) {
			return transfer.NewError(http.StatusNotFound, "object does not exist")
		}
		if err != nil {
			return errors.Wrap(err, "look up object")
		}
		if ptrx.Deref(object.Size, -1) != size {
			return transfer.NewError(http.StatusUnprocessableEntity, "size mismatch")
		}
		return nil
	case storage.Presigner:
		uri := b.URI(oid)
		headSize, err := b.Head(ctx, uri)
		if errors.Is(err, storage.ErrBucketNotFound) {
			return s.bucketMissing(ctx, err)
		}
		if errors.Is(err, storage.ErrNotFound) {
			return transfer.NewError(http.StatusUnprocessableEntity, "object does not exist in storage")
		}
		if err != nil {
			return errors.Wrap(err, "head object")
		}
		if headSize != size {
			return transfer.NewError(http.StatusUnprocessableEntity, "size mismatch")
		}
		storedURI, err := s.db.VerifyObject(ctx, s.repoID, oid, size, uri)
		if err != nil {
			return errors.Wrap(err, "mark object verified")
		}
		if storedURI != uri {
			if delErr := b.Delete(ctx, uri); delErr != nil {
				s.logger.ErrorContext(ctx, "Failed to delete orphan object", "uri", uri, "error", delErr)
			}
		}
		return nil
	default:
		return errors.Newf("storage backend %T does not implement a known transfer mode", s.backend)
	}
}

func (s *transferStore) Get(ctx context.Context, oid string) (io.ReadCloser, int64, error) {
	object, err := s.db.GetRepoObjectByOID(ctx, s.repoID, oid)
	if errors.Is(err, database.ErrObjectNotFound) {
		return nil, 0, transfer.NewError(http.StatusNotFound, "object does not exist")
	}
	if err != nil {
		return nil, 0, errors.Wrap(err, "look up object")
	}
	uri := ptrx.Deref(object.ObjectURI, "")
	size := ptrx.Deref(object.Size, -1)
	if uri == "" || size < 0 {
		return nil, 0, errors.Newf("verified object %s has nil size or uri (schema violation)", oid)
	}

	switch b := s.backend.(type) {
	case storage.Proxier:
		rc, err := b.Open(ctx, uri)
		if err != nil {
			return nil, 0, errors.Wrapf(err, "open object %s", uri)
		}
		return rc, size, nil
	case storage.Presigner:
		url, err := b.PresignGet(ctx, uri)
		if err != nil {
			return nil, 0, errors.Wrap(err, "presign download")
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
		if err != nil {
			return nil, 0, errors.Wrap(err, "build download request")
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			return nil, 0, errors.Wrap(err, "download object")
		}
		if resp.StatusCode != http.StatusOK {
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
			_ = resp.Body.Close()
			err := storage.ResponseError("download object", resp.StatusCode, body)
			if errors.Is(err, storage.ErrBucketNotFound) {
				return nil, 0, s.bucketMissing(ctx, err)
			}
			return nil, 0, err
		}
		if resp.ContentLength >= 0 && resp.ContentLength != size {
			_ = resp.Body.Close()
			return nil, 0, errors.Newf("download object: storage has %s bytes, expected %d", strconv.FormatInt(resp.ContentLength, 10), size)
		}
		return resp.Body, size, nil
	default:
		return nil, 0, errors.Newf("storage backend %T does not implement a known transfer mode", s.backend)
	}
}
