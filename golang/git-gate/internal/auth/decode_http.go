package auth

import (
	"fmt"
	"net/http"
	"strings"

	"gitgate/internal/gate"
	"github.com/gorilla/mux"
)

// newAccessContext builds the base AccessContext shared by all HTTP
// decoders: session, wrapper and per-request header state.
func newAccessContext(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) *AccessContext {
	m := mux.Vars(r)
	ac := &AccessContext{
		AuthServer:    authServer,
		Session:       gate.NewSessionID(),
		UA:            ua,
		InternalToken: internalToken,
		PathNode:      strings.TrimSuffix(m["pwn"], ".git"),
		ClientHost:    r.Host,
	}

	ac.ErrWrapper = NewWrapper(repoPrefix, ac.Session, rpcServerPort)
	ac.ParseAuth(r)

	return ac
}

// DecodeInfoRefs builds an AccessContext for GET /info/refs requests.
func DecodeInfoRefs(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	ac.IsInfo = true

	service := r.FormValue("service")
	switch service {
	case "git-upload-pack":
		ac.Operate = OPERATE_INFO_UPLOAD_PACK
		ac.Action = ACTION_DOWNLOAD
		ac.CMD = UPLOADPACK
	case "git-receive-pack":
		ac.Operate = OPERATE_INFO_RECEIVE_PACK
		ac.Action = ACTION_PUSH
		ac.CMD = RECEIVEPACK
	default:
		// Not a git client; skip logging
		return nil, fmt.Errorf("Unsupported services '%s'", service)
	}

	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)

	return ac, nil
}

// DecodeUploadPack builds an AccessContext for git-upload-pack (clone/fetch).
func DecodeUploadPack(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	ac.Action = ACTION_DOWNLOAD
	ac.CMD = UPLOADPACK
	ac.Operate = OPERATE_UPLOAD_PACK
	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)
	return ac, nil
}

// DecodeReceivePack builds an AccessContext for git-receive-pack (push).
func DecodeReceivePack(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	ac.Action = ACTION_PUSH
	ac.CMD = RECEIVEPACK
	ac.Operate = OPERATE_RECEIVE_PACK
	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)
	return ac, nil
}

// DecodeLFS builds an AccessContext for a Git LFS Batch API request
// (batch, object upload/download, verify). LFS access follows git access:
// uploads need push rights, downloads need clone rights.
func DecodeLFS(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int, upload bool) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	if upload {
		ac.Action = ACTION_PUSH
		ac.CMD = RECEIVEPACK
		ac.Operate = OPERATE_LFS_UPLOAD
	} else {
		ac.Action = ACTION_DOWNLOAD
		ac.CMD = UPLOADPACK
		ac.Operate = OPERATE_LFS_DOWNLOAD
	}
	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)
	return ac, nil
}

// DecodeArchiveBasic builds an AccessContext for archive downloads via
// Basic auth.
func DecodeArchiveBasic(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	ac.Action = ACTION_DOWNLOAD
	ac.CMD = PSEUDOARCHIVE
	ac.Operate = OPERATE_DOWNLOAD_ARCHIVE
	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)
	return ac, nil
}

// DecodeProjectRaw builds an AccessContext for raw file requests.
func DecodeProjectRaw(r *http.Request, authServer, ua, repoPrefix, internalToken string, rpcServerPort int) (*AccessContext, error) {
	ac := newAccessContext(r, authServer, ua, repoPrefix, internalToken, rpcServerPort)
	ac.Action = ACTION_DOWNLOAD_PROJECT_RAW
	ac.CMD = PSEUDORAW
	ac.Operate = gate.StrCat(strings.ToLower(r.Method), OPERATE_DOWNLOAD_PROJECT_RAW_POSTFIX)
	ac.ParseLogMsg(r, ACCESS_TYPE_HTTP)

	m := mux.Vars(r)
	ac.RefWithPath = m["ref_with_path"]

	ac.AccessToken = extractAccessToken(r)

	return ac, nil
}

func extractAccessToken(r *http.Request) string {
	header := r.Header.Get("Authorization")

	if strings.HasPrefix(header, "Bearer ") {
		return strings.TrimPrefix(header, "Bearer ")
	}
	return header
}
