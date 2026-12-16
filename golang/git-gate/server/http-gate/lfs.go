package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	internalauth "gitskiff.dev/internalauth"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
)

const (
	// lfsMediaType is the content type of every LFS Batch API response,
	// errors included.
	lfsMediaType = "application/vnd.git-lfs+json"
	// lfsMaxJSONBytes caps batch/verify bodies; they are buffered to be
	// parsed and signed. Matches lfsd's own limit.
	lfsMaxJSONBytes = 10 << 20
)

var errLFSDisabled = errors.New("Git LFS is not enabled on this server")

// lfsClient forwards requests to lfsd. Redirects (lfsd answers object
// downloads with a 307 to pre-signed storage URLs) go back to the client
// untouched. No overall timeout: object transfers can be large, the
// request context ends them with the client connection.
var lfsClient = &http.Client{
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// hopHeaders are connection-scoped and never forwarded by the proxy.
var hopHeaders = []string{
	"Connection", "Keep-Alive", "Proxy-Authenticate", "Proxy-Authorization",
	"Proxy-Connection", "Te", "Trailer", "Transfer-Encoding", "Upgrade",
}

// handleLFSBatch serves POST /info/lfs/objects/batch. The operation in the
// body decides the git action authorized: upload needs push rights,
// download clone rights.
func (app *App) handleLFSBatch(w http.ResponseWriter, r *http.Request) {
	body, ok := readLFSBody(w, r)
	if !ok {
		return
	}

	var batch struct {
		Operation string `json:"operation"`
	}
	if err := json.Unmarshal(body, &batch); err != nil {
		renderLFSError(w, "invalid JSON body", http.StatusBadRequest)
		return
	}
	if batch.Operation != "upload" && batch.Operation != "download" {
		renderLFSError(w, `operation must be "upload" or "download"`, http.StatusBadRequest)
		return
	}

	app.serveLFS(w, r, batch.Operation == "upload", body)
}

// handleLFSVerify serves POST /info/lfs/objects/verify, the last step of
// an upload.
func (app *App) handleLFSVerify(w http.ResponseWriter, r *http.Request) {
	body, ok := readLFSBody(w, r)
	if !ok {
		return
	}
	app.serveLFS(w, r, true, body)
}

// handleLFSObject serves GET/PUT /info/lfs/objects/{oid}: the object
// transfer itself, streamed in both directions.
func (app *App) handleLFSObject(w http.ResponseWriter, r *http.Request) {
	app.serveLFS(w, r, r.Method == http.MethodPut, nil)
}

// readLFSBody buffers a batch/verify body for parsing and signing.
func readLFSBody(w http.ResponseWriter, r *http.Request) ([]byte, bool) {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, lfsMaxJSONBytes))
	if err != nil {
		renderLFSError(w, "request body is too large or unreadable", http.StatusBadRequest)
		return nil, false
	}
	return body, true
}

// serveLFS authorizes the request against Rails like a git clone or push,
// then proxies it to lfsd with an internal signature. A nil body means the
// request body streams through unsigned (object uploads); lfsd checks the
// object against its oid and size instead.
func (app *App) serveLFS(w http.ResponseWriter, r *http.Request, upload bool, body []byte) {
	if len(config.LFS.Server) == 0 {
		renderLFSError(w, errLFSDisabled.Error(), http.StatusNotFound)
		return
	}

	authCtx, err := auth.DecodeLFS(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port, upload)
	if err != nil {
		renderLFSError(w, err.Error(), http.StatusBadRequest)
		return
	}

	result, status, err := authCtx.AuthWithCache(app.authCache)
	if err != nil {
		lfsAuthFailure(w, authCtx, err, status)
		return
	}
	// The repository id of the answer names the repository to lfsd, which
	// keys its links by it rather than by the client's owner/repo path.
	if result.ProjectID <= 0 {
		authCtx.LogMsg.ResponseCode = http.StatusBadGateway
		authCtx.LogMsg.ErrorMsg = "Auth error: authorize response carries no repository id"
		logger.ErrorWithFormat(authCtx.LogMsg)
		logger.AccessWithFormat(authCtx.LogMsg)
		renderLFSError(w, "LFS server is unavailable", http.StatusBadGateway)
		return
	}

	begin := time.Now()
	logMsg := &authCtx.LogMsg
	resp, err := forwardLFS(r, body, result.ProjectID)
	if err != nil {
		logMsg.ResponseCode = http.StatusBadGateway
		logMsg.ErrorMsg = gate.StrCat("LFS server error: ", err.Error())
		logger.ErrorWithFormat(*logMsg)
		renderLFSError(w, "LFS server is unavailable", http.StatusBadGateway)
		return
	}
	defer func() { _ = resp.Body.Close() }()

	header := w.Header()
	for k, v := range resp.Header {
		header[k] = v
	}
	for _, h := range hopHeaders {
		header.Del(h)
	}
	w.WriteHeader(resp.StatusCode)
	written, err := io.Copy(w, resp.Body)

	logMsg.ProcessingTime = time.Since(begin).Milliseconds()
	logMsg.ResponseCode = resp.StatusCode
	logMsg.ResBytes = written
	if err != nil {
		logMsg.ErrorMsg = gate.StrCat("LFS io copy error: ", err.Error())
		logger.ErrorWithFormat(*logMsg)
		return
	}
	logger.AccessWithFormat(*logMsg)
}

// forwardLFS sends the request to lfsd under the authorized repository's
// id: the client's path (owner/repo) follows it and only builds the hrefs
// lfsd hands back. The client's headers (Authorization included: lfsd
// echoes it into the batch hrefs) are kept; the X-Internal-* signature
// over method, path, body is what lfsd actually trusts, so the repository
// the request is for is covered by it.
func forwardLFS(r *http.Request, body []byte, repoID int) (*http.Response, error) {
	target := gate.StrCat(strings.TrimSuffix(config.LFS.Server, "/"), "/internal/repos/", strconv.Itoa(repoID), r.URL.RequestURI())

	var reqBody io.Reader = r.Body
	contentLength := r.ContentLength
	if body != nil {
		reqBody = bytes.NewReader(body)
		contentLength = int64(len(body))
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, target, reqBody)
	if err != nil {
		return nil, err
	}
	req.ContentLength = contentLength
	req.Header = r.Header.Clone()
	for _, h := range hopHeaders {
		req.Header.Del(h)
	}
	internalauth.SignRequest(req, config.App.InternalToken, body)

	return lfsClient.Do(req)
}

// lfsAuthFailure logs a failed authorization and answers in the LFS error
// format. A 401 carries the Basic challenge so git-lfs asks the credential
// helper and retries.
func lfsAuthFailure(w http.ResponseWriter, authCtx *auth.AccessContext, err error, status int) {
	authCtx.LogMsg.ResponseCode = status
	authCtx.LogMsg.ErrorMsg = gate.StrCat("Auth error: ", err.Error())

	if status == http.StatusUnauthorized {
		w.Header().Set("LFS-Authenticate", config.App.BasicRealm)
		w.Header().Set("WWW-Authenticate", config.App.BasicRealm)
	} else {
		logger.ErrorWithFormat(authCtx.LogMsg)
	}
	logger.AccessWithFormat(authCtx.LogMsg)

	if status == http.StatusRequestTimeout {
		err = auth.ErrRequestTimeout
	}
	renderLFSError(w, authCtx.ErrWrapper.Sanitize(err), status)
}

// renderLFSError writes {"message": ...} with the LFS media type, the
// error format git-lfs prints to the user.
func renderLFSError(w http.ResponseWriter, message string, status int) {
	w.Header().Set("Content-Type", lfsMediaType)
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"message": message})
}
