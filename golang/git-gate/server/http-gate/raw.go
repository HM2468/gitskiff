package main

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"net/url"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"gitgate/internal/gate"
	"gitgate/internal/proxy"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	// Heuristic size bounds for files that could be LFS pointers, see
	// https://github.com/git-lfs/git-lfs/blob/master/docs/spec.md#the-pointer
	lfsPointerMinSize = 120
	lfsPointerMaxSize = 200
	lfsSpecPrefix     = "version https://git-lfs.github.com/spec"

	etagFormat = "W/\"%s\""

	cacheControlNoCache    = "no-cache"
	cacheControlPublic     = "public, max-age=60"
	cacheControlPublicLong = "public, max-age=300"

	repositoryOrFileNotFound = "Repository or file not found"
)

var (
	lfsOIDPattern  = regexp.MustCompile("(sha256:)([0-9a-f]{64})")
	lfsSizePattern = regexp.MustCompile("(size )([0-9]+)")
)

// rawVars is the raw request target: ref plus file path.
type rawVars struct {
	Ref      string
	FilePath string
}

// lfsPointer is a candidate LFS pointer file used to build the
// redirect to the LFS storage service.
type lfsPointer struct {
	data      []byte
	projectID int
	fileName  string
	w         http.ResponseWriter
	r         *http.Request
}

func newLfsPointer(data []byte, projectID int, fileName string, w http.ResponseWriter, r *http.Request) *lfsPointer {
	return &lfsPointer{
		data:      data,
		projectID: projectID,
		fileName:  fileName,
		w:         w,
		r:         r,
	}
}

// oidAndSize extracts the oid and size fields from the pointer bytes.
func (l *lfsPointer) oidAndSize() (string, string, error) {
	str := string(l.data)

	oid := strings.TrimPrefix(lfsOIDPattern.FindString(str), "sha256:")
	size := strings.TrimPrefix(lfsSizePattern.FindString(str), "size ")

	return oid, size, nil
}

// redirect issues a signed redirect to the LFS storage service
// (config.LFS.Host), valid for 20 minutes.
func (l *lfsPointer) redirect() error {
	oid, size, err := l.oidAndSize()
	if err != nil || len(oid) == 0 || len(size) == 0 {
		return fmt.Errorf("Decode lfs pointer error")
	}

	expiresAt := time.Now().Unix() + 20*60
	path := fmt.Sprintf("/api/lfs/storage/projects/%d/%s", l.projectID, oid)
	signature, err := l.signURL(path, "GET", expiresAt)
	if err != nil {
		return fmt.Errorf("Generate signature error")
	}

	target := fmt.Sprintf("%s%s?Expires=%d&Signature=%s&FileName=%s", config.LFS.Host, path, expiresAt, signature, l.fileName)

	http.Redirect(l.w, l.r, target, http.StatusFound)
	return nil
}

// signURL computes the HMAC-SHA256 signature expected by the LFS
// storage service.
func (l *lfsPointer) signURL(path, method string, expiresAt int64) (string, error) {
	salt := fmt.Sprintf("%s\n%s\n%d", method, path, expiresAt)
	h := hmac.New(sha256.New, []byte(config.LFS.Token))
	if _, err := h.Write([]byte(salt)); err != nil {
		return "", err
	}

	return url.QueryEscape(base64.StdEncoding.EncodeToString(h.Sum(nil))), nil
}

// isLfsPointerFormat reports whether the blob starts with the LFS
// spec prefix.
func isLfsPointerFormat(b []byte) bool {
	return bytes.HasPrefix(b, []byte(lfsSpecPrefix))
}

// couldBeLfsPointer reports whether a blob of this size could be an
// LFS pointer at all.
func couldBeLfsPointer(size int64) bool {
	return size >= lfsPointerMinSize && size <= lfsPointerMaxSize
}

// transferRaw streams a raw file from gitaly, applying ETag/304
// handling, the optional raw-domain redirect and LFS pointer
// redirects.
func (app *App) transferRaw(w http.ResponseWriter, r *http.Request, transport *TransportContext) {
	logMsg := transport.LogMsg
	logMsg.ResponseCode = http.StatusOK
	ctx, cancel := context.WithTimeout(context.Background(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.dialGRPC(ctx, transport)
	if err != nil {
		logMsg.ResponseCode = http.StatusInternalServerError
		logMsg.ErrorMsg = gate.StrCat("Get grpc conn error: ", err.Error())
		renderError(w, transport.ErrWrapper.Sanitize(err), http.StatusInternalServerError)
		return
	}

	begin := time.Now().UnixNano()
	defer func() {
		logMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000

		if logMsg.ResponseCode != http.StatusOK &&
			logMsg.ResponseCode != http.StatusFound &&
			logMsg.ResponseCode != http.StatusTemporaryRedirect &&
			logMsg.ResponseCode != http.StatusNotModified {
			logger.ErrorWithFormat(logMsg)
		}

		logger.AccessWithFormat(logMsg)
	}()

	commitClient := gitalypb.NewCommitServiceClient(conn)
	treeEntry, err := commitClient.TreeEntry(ctx, &gitalypb.TreeEntryRequest{
		Repository: transport.repository(),
		Revision:   []byte(transport.Raw.Ref),
		Path:       []byte(transport.Raw.FilePath),
	})
	if err != nil {
		logMsg.ResponseCode = http.StatusInternalServerError
		logMsg.ErrorMsg = gate.StrCat("Grpc GetRaw error: ", err.Error())
		renderError(w, transport.ErrWrapper.Sanitize(err), http.StatusInternalServerError)
		return
	}

	resp, err := treeEntry.Recv()
	if err != nil {
		responseStatus := http.StatusInternalServerError
		message := gate.StrCat("Grpc GetRaw Recv error: ", err.Error())
		if status.Convert(err).Code() == codes.NotFound {
			responseStatus = http.StatusNotFound
			message = repositoryOrFileNotFound
		}
		logMsg.ResponseCode = responseStatus
		logMsg.ErrorMsg = message
		renderError(w, transport.ErrWrapper.Sanitize(errors.New(message)), responseStatus)
		return
	}
	entrySize := resp.GetSize()

	// ETag / conditional request handling
	etag := fmt.Sprintf(etagFormat, resp.GetOid())
	w.Header().Set("ETag", etag)

	cacheControl := cacheControlNoCache
	if transport.RawIsPublic {
		cacheControl = cacheControlPublic
	}
	w.Header().Set("Cache-Control", cacheControl)

	if r.Header.Get("If-None-Match") == etag {
		logMsg.ResponseCode = http.StatusNotModified
		w.WriteHeader(http.StatusNotModified)
		return
	}

	contentType := "text/plain; charset=utf-8"
	if ext := filepath.Ext(transport.Raw.FilePath); len(ext) != 0 {
		if mimeType := mime.TypeByExtension(ext); len(mimeType) > 0 && !strings.HasPrefix(mimeType, "text/html") {
			contentType = mimeType
		}
	}
	w.Header().Set("Content-Type", contentType)

	// Redirect public raw requests to the dedicated raw domain
	// (optional).
	if config.Raw.NotHost(r.Host) && transport.RawIsPublic {
		w.Header().Set("Cache-Control", cacheControlPublic)

		redirectURL := *r.URL
		redirectURL.Scheme = config.Raw.Scheme
		redirectURL.Host = config.Raw.Host
		http.Redirect(w, r, redirectURL.String(), http.StatusFound)
		return
	}

	// Small files stream straight to the client; LFS-pointer-sized
	// blobs are buffered for inspection.
	var out io.Writer
	var buf bytes.Buffer
	var headBytes int
	if couldBeLfsPointer(entrySize) {
		buf.Write(resp.GetData())
		out = &buf
	} else {
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; sandbox")
		headBytes, _ = w.Write(resp.GetData())
		out = w
	}

	disposition := fmt.Sprintf("inline; filename='%s'", filepath.Base(transport.Raw.FilePath))
	if entrySize > 5*gate.MB {
		disposition = "attachment"
	}
	w.Header().Set("Content-Disposition", disposition)

	body := streamio.NewReader(func() ([]byte, error) {
		resp, err := treeEntry.Recv()
		return resp.GetData(), err
	})

	written, err := proxy.CopyTo(out, body)
	if err != nil {
		logMsg.ResponseCode = http.StatusInternalServerError
		logMsg.ErrorMsg = gate.StrCat("Grpc GetRaw io copy error: ", err.Error())
		renderError(w, transport.ErrWrapper.Sanitize(err), http.StatusInternalServerError)
		return
	}

	logMsg.ResBytes = written + int64(headBytes)

	if !couldBeLfsPointer(entrySize) {
		return
	}

	if !isLfsPointerFormat(buf.Bytes()) {
		_, _ = w.Write(buf.Bytes())
		return
	}

	// LFS redirect disabled: serve the pointer bytes inline
	if config.LFS.Host == "" {
		_, _ = w.Write(buf.Bytes())
		return
	}

	logMsg.ResponseCode = http.StatusFound

	pointer := newLfsPointer(buf.Bytes(), transport.ProjectID, filepath.Base(transport.Raw.FilePath), w, r)
	if err := pointer.redirect(); err == nil {
		return
	}

	// On redirect failure fall back to the pointer bytes with 202
	logMsg.ResponseCode = http.StatusAccepted
	logMsg.ErrorMsg = err.Error()
	w.WriteHeader(http.StatusAccepted)
	_, _ = w.Write(buf.Bytes())
}
