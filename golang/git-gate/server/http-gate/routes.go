package main

import (
	"errors"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
	"gitgate/internal/proxy"
	"github.com/gorilla/mux"
)

// filterGitProtocol keeps only protocol v2 announcements (they start
// with "version=").
func filterGitProtocol(protocol string) string {
	if strings.HasPrefix(protocol, gitProtocolPrefix) {
		return protocol
	}
	return ""
}

// authFailure logs a failed authorization and renders the error to the
// client. On 401 the WWW-Authenticate header is set, on other codes
// the error is additionally written to the error log. clientErr (may
// be nil) is the error shown to the client, err the one logged.
func authFailure(w http.ResponseWriter, authCtx *auth.AccessContext, err, clientErr error, status int) {
	authCtx.LogMsg.ResponseCode = status
	authCtx.LogMsg.ErrorMsg = gate.StrCat("Auth error: ", err.Error())

	if status == http.StatusUnauthorized {
		w.Header().Set("WWW-Authenticate", config.App.BasicRealm)
	} else {
		logger.ErrorWithFormat(authCtx.LogMsg)
	}
	logger.AccessWithFormat(authCtx.LogMsg)

	if clientErr == nil {
		clientErr = err
	}
	renderGitError(w, authCtx.ErrWrapper.Sanitize(clientErr), status)
}

// authorizeAndBuild authenticates the request (with cache) and builds
// the transport context for git traffic.
func (app *App) authorizeAndBuild(authCtx *auth.AccessContext, gitProto string) (*TransportContext, int, error) {
	result, status, err := authCtx.AuthWithCache(app.authCache)
	if err != nil {
		return nil, status, err
	}

	return buildTransport(authCtx, result, gitProto)
}

// authorizeRaw authenticates a raw file request and builds its
// transport context. A non-empty href means the auth server ordered a
// redirect.
func authorizeRaw(authCtx *auth.AccessContext) (*TransportContext, int, string, error) {
	result, status, err := authCtx.AuthRaw()
	if err != nil {
		return nil, status, "", err
	}

	if status == http.StatusMovedPermanently {
		return nil, status, result.Href, nil
	}

	transport, status, err := buildTransport(authCtx, result, "")
	if err != nil {
		return nil, status, "", err
	}

	transport.Raw = &rawVars{
		Ref:      result.Ref,
		FilePath: result.FilePath,
	}

	return transport, status, "", nil
}

// buildTransport maps an auth result onto the transport context used
// by the gitaly streaming handlers.
func buildTransport(authCtx *auth.AccessContext, result *auth.AccessResult, gitProto string) (*TransportContext, int, error) {
	authCtx.LogMsg.StorageName = result.Address
	authCtx.LogMsg.GL_ID = gate.StrCat("user-", strconv.Itoa(result.UID))

	if result.IsPrivate {
		authCtx.LogMsg.ProjectType = "private"
	} else {
		authCtx.LogMsg.ProjectType = "public"
	}

	return &TransportContext{
		Address:             proxy.GrpcAddress(result.Address, config.GRPC.Port),
		StorageName:         result.Address,
		GitProtocol:         filterGitProtocol(gitProto),
		GlID:                authCtx.LogMsg.GL_ID,
		ProjectID:           result.ProjectID,
		GlRepository:        result.GlRepository,
		PathNode:            authCtx.PathNode,
		RepoRelativePath:    strings.TrimPrefix(result.Path, config.GRPC.RepoPrefix),
		ErrWrapper:          authCtx.ErrWrapper,
		DenyNonFastForwards: result.DenyNonFastForwards,
		PushChecks:          result.PushChecks,
		Emails:              result.Emails,
		IsPush:              authCtx.Action == auth.ACTION_PUSH,
		LogMsg:              authCtx.LogMsg,
		RawIsPublic:         result.RawIsPublic,
		HiddenRefs:          result.HiddenRefs,
		IsPrivate:           result.IsPrivate,
	}, 0, nil
}

// handleInfoRefs serves GET /info/refs: the smart HTTP ref
// advertisement.
func (app *App) handleInfoRefs(w http.ResponseWriter, r *http.Request) {
	authCtx, err := auth.DecodeInfoRefs(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port)
	if err != nil {
		renderGitError(w, err.Error(), http.StatusBadRequest)
		return
	}

	transport, status, err := app.authorizeAndBuild(authCtx, r.Header.Get("Git-Protocol"))
	if err != nil {
		clientErr := err
		if status == http.StatusRequestTimeout {
			clientErr = auth.ErrRequestTimeout
		}
		authFailure(w, authCtx, err, clientErr, status)
		return
	}

	app.transferInfoRefs(w, r, transport)
}

// handleUploadPack serves POST /git-upload-pack: clone / fetch.
func (app *App) handleUploadPack(w http.ResponseWriter, r *http.Request) {
	authCtx, err := auth.DecodeUploadPack(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port)
	if err != nil {
		renderGitError(w, err.Error(), http.StatusBadRequest)
		return
	}

	transport, status, err := app.authorizeAndBuild(authCtx, r.Header.Get("Git-Protocol"))
	if err != nil {
		authFailure(w, authCtx, err, nil, status)
		return
	}

	app.transferPack(w, r, transport)
}

// handleReceivePack serves POST /git-receive-pack: push.
func (app *App) handleReceivePack(w http.ResponseWriter, r *http.Request) {
	authCtx, err := auth.DecodeReceivePack(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port)
	if err != nil {
		renderGitError(w, err.Error(), http.StatusBadRequest)
		return
	}

	transport, status, err := app.authorizeAndBuild(authCtx, r.Header.Get("Git-Protocol"))
	if err != nil {
		authFailure(w, authCtx, err, nil, status)
		return
	}

	app.transferPack(w, r, transport)
}

// handleArchiveDownload serves GET /repository/archive/{revision}:
// archive download via Basic auth.
func (app *App) handleArchiveDownload(w http.ResponseWriter, r *http.Request) {
	authCtx, err := auth.DecodeArchiveBasic(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port)
	if err != nil {
		renderGitError(w, err.Error(), http.StatusBadRequest)
		return
	}

	transport, status, err := app.authorizeAndBuild(authCtx, r.Header.Get("Git-Protocol"))
	if err != nil {
		authCtx.LogMsg.ResponseCode = status
		authCtx.LogMsg.ErrorMsg = gate.StrCat("Auth error: ", err.Error())
		logger.LogWithFormat(authCtx.LogMsg)
		renderGitError(w, authCtx.ErrWrapper.Sanitize(err), status)
		return
	}

	vars := mux.Vars(r)
	repoName := strings.TrimSuffix(filepath.Base(vars["pwn"]), ".git")

	revisionWithFormat, err := url.PathUnescape(vars["revision_with_format"])
	if err != nil {
		status = http.StatusInternalServerError
		authCtx.LogMsg.ResponseCode = status
		authCtx.LogMsg.ErrorMsg = gate.StrCat("PathUnescape url error: ", err.Error())
		logger.LogWithFormat(authCtx.LogMsg)
		renderGitError(w, authCtx.ErrWrapper.Sanitize(errors.New("PathUnescape url error")), status)
		return
	}
	transport.Archive.parseRevision(revisionWithFormat)
	transport.Archive.buildPrefix(repoName)
	transport.Archive.Dir = r.URL.Query().Get("Archive_dir")

	app.transferArchive(w, r, transport)
}

// handleRaw serves GET|HEAD /raw/{ref_with_path}: raw file content
// with optional redirects (raw domain, LFS storage).
func (app *App) handleRaw(w http.ResponseWriter, r *http.Request) {
	authCtx, err := auth.DecodeProjectRaw(r, config.App.AuthServer, AGENT, config.GRPC.RepoPrefix, config.App.InternalToken, config.GRPC.Port)
	if err != nil {
		renderError(w, err.Error(), http.StatusBadRequest)
		return
	}

	transport, status, href, err := authorizeRaw(authCtx)
	if err != nil {
		// For bad request and project locked, we allow cached responses
		if status == http.StatusBadRequest || status == http.StatusLocked {
			w.Header().Set("Cache-Control", cacheControlPublicLong)
		}
		authCtx.LogMsg.ResponseCode = status
		authCtx.LogMsg.ErrorMsg = gate.StrCat("Route error: ", err.Error())
		logger.LogWithFormat(authCtx.LogMsg)
		renderError(w, authCtx.ErrWrapper.Sanitize(errors.New(authCtx.LogMsg.ErrorMsg)), status)
		return
	}

	// In some special cases the auth server orders a redirect
	if status == http.StatusMovedPermanently {
		authCtx.LogMsg.ResponseCode = status
		logger.AccessWithFormat(authCtx.LogMsg)
		http.Redirect(w, r, href, status)
		return
	}

	app.transferRaw(w, r, transport)
}

// handleStatus serves the health check endpoint.
func (app *App) handleStatus(w http.ResponseWriter, r *http.Request) {
}
