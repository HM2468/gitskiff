package main

import (
	"context"
	"fmt"
	"strconv"

	"gitgate/internal/auth"
	"gitgate/internal/gitalyssh"
	"gitgate/internal/proxy"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// TransportContext carries the per-request state from authorization to
// the gitaly streaming handlers.
type TransportContext struct {
	Address             string        // grpc address, like 'tcp://127.0.0.1:9999'
	StorageName         string        // gitaly storage name
	GitProtocol         string        // git protocol, like 'version=2'
	IsPush              bool          // push (receive-pack) request?
	GlID                string        // will be set to env GL_ID
	PathNode            string        // "owner/repo", will be set to env GL_PWN
	RepoRelativePath    string        // repo path relative to config.GRPC.RepoPrefix
	GlRepository        string        // gitaly GL_REPOSITORY, like 'repo-123'
	ErrWrapper          *auth.Wrapper // sanitizes error messages for clients
	DenyNonFastForwards bool          `json:"dnffs"`
	PushChecks          bool          `json:"push_checks,omitempty"` // update hook push checks enabled
	Emails              string        `json:"emails,omitempty"`      // block email exposure
	HiddenRefs          []string
}

// repository builds the gitaly repository identifier for this request.
func (tc *TransportContext) repository() *gitalypb.Repository {
	return &gitalypb.Repository{
		StorageName:   tc.StorageName,
		RelativePath:  tc.RepoRelativePath,
		GlProjectPath: tc.PathNode,
		GlRepository:  tc.GlRepository,
	}
}

// gitConfigOptions assembles the git config options for the request:
// hidden refs (pull, plus push-only ones) and the
// deny-non-fast-forwards guard.
func (tc *TransportContext) gitConfigOptions() []string {
	opts := append([]string{}, proxy.HiddenRefsPull...)
	opts = proxy.AppendHiddenRefs(opts, tc.HiddenRefs)

	if tc.IsPush {
		opts = append(opts, proxy.HiddenRefsPush...)
		// Sent on every push as a command-line config: it overrides the
		// repository config, so Rails no longer needs to write it there.
		opts = append(opts, "receive.denyNonFastForwards="+strconv.FormatBool(tc.DenyNonFastForwards))
	}
	return opts
}

// streamUploadPack proxies one `git-upload-pack` exchange: clone /
// fetch.
func (app *App) streamUploadPack(sess *Session, tc *TransportContext) (int, error) {
	ctx, cancel := context.WithTimeout(context.Background(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.grpcPool.Dial(ctx, tc.Address, config.App.InternalToken)
	if err != nil {
		return statusNotice, fmt.Errorf("Get grpc conn error: %s", err.Error())
	}

	req := &gitalypb.SSHUploadPackWithSidechannelRequest{
		Repository:       tc.repository(),
		GitProtocol:      tc.GitProtocol,
		GitConfigOptions: tc.gitConfigOptions(),
		AppSession:       sess.LogMsg.Session,
	}

	_, reqBytes, resBytes, err := gitalyssh.UploadPack(ctx, conn, app.sidechannelRegistry, sess.sess, sess.sess, sess.sess.Stderr(), req)
	if err != nil {
		return statusNotice, fmt.Errorf("Grpc Upload Pack error: %s", err.Error())
	}

	sess.LogMsg.ReqBytes = reqBytes
	sess.LogMsg.ResBytes = resBytes
	return statusOK, nil
}

// streamReceivePack proxies one `git-receive-pack` exchange: push.
func (app *App) streamReceivePack(sess *Session, tc *TransportContext) (int, error) {
	ctx, cancel := context.WithTimeout(context.Background(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.grpcPool.Dial(ctx, tc.Address, config.App.InternalToken)
	if err != nil {
		return statusNotice, fmt.Errorf("Get grpc conn error: %s", err.Error())
	}

	req := &gitalypb.SSHReceivePackRequest{
		Repository:       tc.repository(),
		GitProtocol:      tc.GitProtocol,
		GitConfigOptions: tc.gitConfigOptions(),
		GlId:             tc.GlID,
		PushChecks:       proxy.FilterBool(tc.PushChecks),
		RoaEnable:        "0",
		AppEmails:        tc.Emails,
		AppSession:       sess.LogMsg.Session,
	}

	_, reqBytes, resBytes, err := gitalyssh.ReceivePack(ctx, conn, sess.sess, sess.sess, sess.sess.Stderr(), req)
	if err != nil {
		return statusNotice, fmt.Errorf("Grpc Receive Pack error: %s", err.Error())
	}

	sess.LogMsg.ReqBytes = reqBytes
	sess.LogMsg.ResBytes = resBytes
	return statusOK, nil
}

// streamUploadArchive proxies one `git-upload-archive` exchange.
// Unlike the pack handlers it uses a cancellable context so the
// archive stream ends with the session.
func (app *App) streamUploadArchive(sess *Session, tc *TransportContext) (int, error) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	conn, err := app.grpcPool.Dial(ctx, tc.Address, config.App.InternalToken)
	if err != nil {
		return statusNotice, fmt.Errorf("Get grpc conn error: %s", err.Error())
	}

	req := &gitalypb.SSHUploadArchiveRequest{
		Repository: tc.repository(),
		AppSession: sess.LogMsg.Session,
	}

	_, reqBytes, resBytes, err := gitalyssh.UploadArchive(ctx, conn, sess.sess, sess.sess, sess.sess.Stderr(), req)
	if err != nil {
		return statusNotice, fmt.Errorf("Grpc Upload Archive error: %s", err.Error())
	}

	sess.LogMsg.ReqBytes = reqBytes
	sess.LogMsg.ResBytes = resBytes
	return statusOK, nil
}
