package main

import (
	"compress/gzip"
	"context"
	"errors"
	"net/http"
	"strconv"
	"time"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
	"gitgate/internal/logging"
	"gitgate/internal/proxy"
	"gitskiff.dev/gitaly/v15/client"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	contentTypeRefsDownload = "application/x-git-upload-pack-advertisement"
	contentTypeRefsPush     = "application/x-git-receive-pack-advertisement"
	contentTypePackDownload = "application/x-git-upload-pack-result"
	contentTypePackPush     = "application/x-git-receive-pack-result"

	gitProtocolPrefix = "version="
)

// TransportContext carries the per-request state from authorization to
// the gitaly streaming handlers.
type TransportContext struct {
	Address             string         // grpc address, like 'tcp://127.0.0.1:9999'
	StorageName         string         // gitaly storage name
	GitProtocol         string         // git protocol, like 'version=2'
	IsPush              bool           // push (receive-pack) request?
	GlID                string         // will be set to env GL_ID
	PathNode            string         // "owner/repo", will be set to env GL_PWN
	RepoRelativePath    string         // repo path relative to config.GRPC.RepoPrefix
	ProjectID           int            // project id
	GlRepository        string         // gitaly GL_REPOSITORY, like 'repo-123'
	Raw                 *rawVars       // only used by the raw handler
	Archive             archiveVars    // only used by the archive handler
	LogMsg              logging.LogMsg // fields written to access/error logs
	ErrWrapper          *auth.Wrapper  // sanitizes error messages for clients
	DenyNonFastForwards bool           `json:"dnffs"`
	PushChecks          bool           `json:"push_checks,omitempty"` // update hook push checks enabled
	Emails              string         `json:"emails,omitempty"`      // block email exposure
	RawIsPublic         bool
	HiddenRefs          []string
	IsPrivate           bool
}

// repository builds the gitaly repository identifier for this request.
func (tp *TransportContext) repository() *gitalypb.Repository {
	return &gitalypb.Repository{
		StorageName:   tp.StorageName,
		RelativePath:  tp.RepoRelativePath,
		GlProjectPath: tp.PathNode,
		GlRepository:  tp.GlRepository,
	}
}

// gitConfigOptions assembles the git config options for a pack
// request: hidden refs (pull, plus push-only ones) and the
// deny-non-fast-forwards guard.
func (tp *TransportContext) gitConfigOptions() []string {
	opts := append([]string{}, proxy.HiddenRefsPull...)
	opts = proxy.AppendHiddenRefs(opts, tp.HiddenRefs)

	if tp.IsPush {
		opts = append(opts, proxy.HiddenRefsPush...)
		// Sent on every push as a command-line config: it overrides the
		// repository config, so Rails no longer needs to write it there.
		opts = append(opts, "receive.denyNonFastForwards="+strconv.FormatBool(tp.DenyNonFastForwards))
	}
	return opts
}

// dialGRPC opens a gitaly connection from the pool with the shared
// request timeout.
func (app *App) dialGRPC(ctx context.Context, transport *TransportContext) (*grpc.ClientConn, error) {
	return app.grpcPool.Dial(ctx, transport.Address, config.App.InternalToken)
}

// failRequest logs a failed gitaly exchange and renders a sanitized
// error to the client.
func failRequest(w http.ResponseWriter, logMsg logging.LogMsg, transport *TransportContext, message string, status int) {
	logMsg.ResponseCode = status
	logMsg.ErrorMsg = message
	logger.LogWithFormat(logMsg)
	renderGitError(w, transport.ErrWrapper.Sanitize(errors.New(logMsg.ErrorMsg)), status)
}

// transferInfoRefs proxies the smart HTTP ref advertisement.
func (app *App) transferInfoRefs(w http.ResponseWriter, r *http.Request, transport *TransportContext) {
	logMsg := transport.LogMsg

	ctx, cancel := context.WithTimeout(context.Background(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.dialGRPC(ctx, transport)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Get grpc conn error: ", err.Error()), http.StatusInternalServerError)
		return
	}
	smartClient := gitalypb.NewSmartHTTPServiceClient(conn)

	req := &gitalypb.InfoRefsRequest{
		Repository:       transport.repository(),
		AppSession:       logMsg.Session,
		GitConfigOptions: proxy.AppendHiddenRefs(nil, transport.HiddenRefs),
	}
	if len(transport.GitProtocol) != 0 {
		req.GitProtocol = transport.GitProtocol
	}

	var stream interface {
		Recv() (*gitalypb.InfoRefsResponse, error)
	}
	if transport.IsPush {
		stream, err = smartClient.InfoRefsReceivePack(ctx, req)
	} else {
		stream, err = smartClient.InfoRefsUploadPack(ctx, req)
	}
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Build grpc client error: ", err.Error()), http.StatusInternalServerError)
		return
	}

	begin := time.Now().UnixNano()

	reader := streamio.NewReader(func() ([]byte, error) {
		resp, err := stream.Recv()
		return resp.GetData(), err
	})

	contentType := contentTypeRefsDownload
	if transport.IsPush {
		contentType = contentTypeRefsPush
	}
	w.Header().Set("Content-Type", contentType)

	written, err := proxy.CopyTo(w, reader)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Grpc io copy error: ", err.Error()), http.StatusInternalServerError)
		return
	}

	logMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000
	logMsg.ResponseCode = http.StatusOK
	logMsg.ResBytes = written
	logger.AccessWithFormat(logMsg)
}

// transferPack proxies POST /git-upload-pack and /git-receive-pack. The
// context follows the client connection: a client disconnect cancels the
// gRPC call and frees the git process on the storage node.
func (app *App) transferPack(w http.ResponseWriter, r *http.Request, transport *TransportContext) {
	logMsg := transport.LogMsg
	ctx, cancel := context.WithTimeout(r.Context(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.dialGRPC(ctx, transport)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Get grpc conn error: ", err.Error()), http.StatusInternalServerError)
		return
	}
	smartClient := gitalypb.NewSmartHTTPServiceClient(conn)

	var message string
	if transport.IsPush {
		message = app.postReceivePack(ctx, smartClient, w, r, transport, logMsg)
	} else {
		message = app.postUploadPack(ctx, smartClient, w, r, transport, logMsg)
	}
	if message != "" {
		failRequest(w, logMsg, transport, message, http.StatusInternalServerError)
	}
}

// postUploadPack streams one upload-pack exchange over the sidechannel
// RPC: the packfile negotiation and pack data flow over a raw stream
// multiplexed on the gRPC connection instead of gRPC messages. It returns
// an error message for the caller to render; failures after the response
// started are logged here instead.
func (app *App) postUploadPack(ctx context.Context, smartClient gitalypb.SmartHTTPServiceClient,
	w http.ResponseWriter, r *http.Request, transport *TransportContext, logMsg logging.LogMsg) string {

	body := r.Body
	if r.Header.Get("Content-Encoding") == "gzip" {
		gz, err := gzip.NewReader(r.Body)
		if err != nil {
			return gate.StrCat("Build gzip body error: ", err.Error())
		}
		body = gz
	}
	defer body.Close()
	begin := time.Now().UnixNano()

	reqCounter := &proxy.CountingReader{R: body}
	resCounter := &proxy.CountingWriter{W: w}

	// exchange runs one sidechannel round trip.
	exchange := func() error {
		ctx, waiter := app.sidechannelRegistry.Register(ctx, func(conn client.SidechannelConn) error {
			// The request body flows first; half-close to signal its end,
			// then drain the response until the server closes.
			w.Header().Set("Content-Type", contentTypePackDownload)
			if _, err := proxy.CopyTo(conn, reqCounter); err != nil {
				return err
			}
			if err := conn.CloseWrite(); err != nil {
				return err
			}
			_, err := proxy.CopyTo(resCounter, conn)
			return err
		})
		defer func() {
			// After an RPC error the callback never ran; that is expected
			// and must not mask the RPC error.
			_ = waiter.Close()
		}()

		req := &gitalypb.PostUploadPackWithSidechannelRequest{
			Repository:       transport.repository(),
			GitConfigOptions: transport.gitConfigOptions(),
			GitProtocol:      transport.GitProtocol,
			AppSession:       logMsg.Session,
		}
		if _, err := smartClient.PostUploadPackWithSidechannel(ctx, req); err != nil {
			return err
		}
		return waiter.Close()
	}

	err := exchange()
	// The server reports retryable sidechannel failures as Unavailable;
	// retry once, but only while nothing has reached the client.
	if err != nil && resCounter.N == 0 && reqCounter.N == 0 && status.Code(err) == codes.Unavailable {
		err = exchange()
	}
	if status.Code(err) == codes.Canceled {
		// the client closed the socket; nothing to report
		return ""
	}
	if err != nil {
		logMsg.ResponseCode = http.StatusInternalServerError
		logMsg.ErrorMsg = gate.StrCat("Grpc upload pack error: ", err.Error())
		logger.ErrorWithFormat(logMsg)
		if resCounter.N > 0 {
			// The pack stream already started; the response cannot be
			// turned into an error page.
			return ""
		}
		return logMsg.ErrorMsg
	}

	logMsg.ResBytes = resCounter.N
	logMsg.ReqBytes = reqCounter.N
	logMsg.ResponseCode = http.StatusOK
	logMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000
	logger.AccessWithFormat(logMsg)
	return ""
}

// postReceivePack streams one receive-pack exchange (push).
func (app *App) postReceivePack(ctx context.Context, smartClient gitalypb.SmartHTTPServiceClient,
	w http.ResponseWriter, r *http.Request, transport *TransportContext, logMsg logging.LogMsg) string {

	stream, err := smartClient.PostReceivePack(ctx)
	if err != nil {
		return gate.StrCat("Build grpc client error: ", err.Error())
	}

	err = stream.Send(&gitalypb.PostReceivePackRequest{
		Repository:       transport.repository(),
		GitConfigOptions: transport.gitConfigOptions(),
		GitProtocol:      transport.GitProtocol,
		GlId:             transport.GlID,
		PushChecks:       proxy.FilterBool(transport.PushChecks),
		RoaEnable:        "0",
		AppEmails:        transport.Emails,
		AppSession:       logMsg.Session,
	})
	if err != nil {
		return gate.StrCat("Build grpc client error: ", err.Error())
	}

	return app.streamPackBody(w, r, transport, logMsg,
		func(p []byte) error { return stream.Send(&gitalypb.PostReceivePackRequest{Data: p}) },
		stream.CloseSend,
		func() ([]byte, error) {
			resp, err := stream.Recv()
			return resp.GetData(), err
		},
	)
}

// streamPackBody streams one receive-pack exchange: forward the
// (optionally gzipped) request body to gitaly, then copy the response
// back. It returns the error to log, or nil on success (which logs
// access).
func (app *App) streamPackBody(w http.ResponseWriter, r *http.Request, transport *TransportContext, logMsg logging.LogMsg,
	send func([]byte) error, closeSend func() error, recv func() ([]byte, error)) string {

	body := r.Body
	if r.Header.Get("Content-Encoding") == "gzip" {
		gz, err := gzip.NewReader(r.Body)
		if err != nil {
			return gate.StrCat("Build gzip body error: ", err.Error())
		}
		body = gz
	}
	defer body.Close()
	begin := time.Now().UnixNano()

	inWriter := streamio.NewWriter(send)
	reqBytes, err := proxy.CopyTo(inWriter, body)
	if err != nil {
		// client closed the socket; nothing to report
		return ""
	}
	_ = closeSend()

	out := streamio.NewReader(recv)

	contentType := contentTypePackDownload
	if transport.IsPush {
		contentType = contentTypePackPush
	}
	w.Header().Set("Content-Type", contentType)

	// - Client will hang up when grpc timeout, We cannot effectively notify the client
	// - GIT BUGS: when git -c protocol.version=2 clone http://someurl/some.git --shallow-since=TIME
	//   TIME format yyMMdd clone will wait long time and git cannot exit. (BUT http connection is closed)
	resBytes, err := proxy.CopyTo(w, out)
	if err != nil {
		logMsg.ResponseCode = http.StatusInternalServerError
		logMsg.ErrorMsg = gate.StrCat("Grpc io copy error: ", err.Error())
		logger.ErrorWithFormat(logMsg)
		return ""
	}

	logMsg.ResBytes = resBytes
	logMsg.ReqBytes = reqBytes
	logMsg.ResponseCode = http.StatusOK
	logMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000
	logger.AccessWithFormat(logMsg)
	return ""
}
