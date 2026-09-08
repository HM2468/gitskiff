package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"strconv"
	"strings"
	"time"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
	"gitgate/internal/logging"
	"gitgate/internal/proxy"
	"github.com/gliderlabs/ssh"
)

// Exit codes reported to the ssh client.
const (
	statusOK     = 0   // success
	statusNotice = 1   // failure, an error message is sent to the client
	statusDenied = 127 // permission denied / unknown command
)

// Header carries the Authorization header returned to git-lfs clients.
type Header struct {
	Authorization string `json:"Authorization"`
}

// LFSAuthorization is the git-lfs authenticate response payload.
type LFSAuthorization struct {
	Header    Header `json:"header"`
	ExpiresAt string `json:"expires_at"`
	Href      string `json:"href,omitempty"`
}

// authorizeAndBuild authenticates the request and builds the transport
// context for the gitaly streaming handlers.
func authorizeAndBuild(authCtx *auth.AccessContext, sess *Session) (*TransportContext, error) {
	if config.App.CheckIPEnabled {
		if raddr, ok := sess.sess.RemoteAddr().(*net.TCPAddr); ok && raddr != nil && raddr.IP != nil {
			authCtx.IPOriginal = raddr.IP.String()
		}
	}

	result, _, err := authCtx.Auth()
	if err != nil {
		return nil, err
	}

	if result.Result != 0 {
		return nil, errors.New("Access denied: \x1b[31m" + result.Message + "\x1b[0m\n")
	}

	if len(result.Address) == 0 {
		return nil, errors.New("Storage[empty] is unreachable")
	}

	sess.LogMsg.StorageName = result.Address

	return &TransportContext{
		Address:             proxy.GrpcAddress(result.Address, config.GRPC.Port),
		StorageName:         result.Address,
		GitProtocol:         sess.env("GIT_PROTOCOL"),
		GlID:                gate.StrCat("key-", strconv.Itoa(int(authCtx.KeyId))),
		PathNode:            authCtx.PathNode,
		GlRepository:        result.GlRepository,
		RepoRelativePath:    strings.TrimPrefix(result.Path, config.GRPC.RepoPrefix),
		ErrWrapper:          &sess.ErrWrapper,
		DenyNonFastForwards: result.DenyNonFastForwards,
		PushChecks:          result.PushChecks,
		Emails:              result.Emails,
		IsPush:              authCtx.Action == auth.ACTION_PUSH,
		HiddenRefs:          result.HiddenRefs,
	}, nil
}

// writeStrings writes the given parts to w as one write.
func writeStrings(w interface{ Write([]byte) (int, error) }, parts ...string) {
	_, _ = w.Write(gate.ByteCat(parts...))
}

// dieInvalidCommand reports an unrecognized command and exits the
// session with 127.
func dieInvalidCommand(s ssh.Session) {
	writeStrings(s.Stderr(), "Invalid command: '", s.RawCommand(), `'
  You appear to be using ssh to clone a git:// URL.
  Make sure your core.gitProxy config option and the
  GIT_PROXY_COMMAND environment variable are NOT set.
`)
	_ = s.Exit(statusDenied)
}

// deployKeyName renders the banner name for a deploy key.
func deployKeyName(name string) string {
	if len(name) == 0 {
		return "Anonymous (DeployKey)"
	}
	return gate.StrCat(name, " (DeployKey)")
}

// prompt prints the welcome banner for shell-less SSH sessions.
func prompt(s ssh.Session) {
	key, ok := s.Context().Value("PublicKey").(auth.PublicKey)
	if !ok {
		writeStrings(s,
			"Hi \x1b[36;01mAnonymous\x1b[0m! You've \x1b[32msuccessfully\x1b[0m authenticated, but ",
			config.App.Logo, " does not provide shell access.\n")
		return
	}

	// Deploy keys get their own banner
	if key.Type == 1 {
		writeStrings(s,
			"Hi \x1b[33;01m", deployKeyName(key.Username), "\x1b[0m! You've \x1b[32msuccessfully\x1b[0m authenticated, but ",
			config.App.Logo, " does not provide shell access.\n",
			"Note: Perhaps the current use is \x1b[33;01mDeployKey.\x1b[0m\n",
			"Note: DeployKey only supports \x1b[33;01mpull/fetch\x1b[0m operations\n")
		return
	}

	// Resolve the username on first use of the key
	if len(key.Username) == 0 {
		authCtx := auth.AccessContext{
			AuthServer:    config.App.AuthServer,
			UA:            UA,
			InternalToken: config.App.InternalToken,
		}
		discovered, err := authCtx.DiscoverEx(key.ID)
		if err != nil || len(discovered.Username) == 0 {
			writeStrings(s,
				"Hi \x1b[36;01mAnonymous\x1b[0m! You've \x1b[32msuccessfully\x1b[0m authenticated, but ",
				config.App.Logo, " does not provide shell access.\n")
			return
		}

		key.Username = discovered.Username
	}

	if len(key.RawUsername) > 0 {
		writeStrings(s,
			"Hi \x1b[36;01m", key.Username, "(@", key.RawUsername, ")",
			"\x1b[0m! You've \x1b[32msuccessfully\x1b[0m authenticated, but ",
			config.App.Logo, " does not provide shell access.\n")
		return
	}

	writeStrings(s,
		"Hi \x1b[36;01m", key.Username,
		"\x1b[0m! You've \x1b[32msuccessfully\x1b[0m authenticated, but ",
		config.App.Logo, " does not provide shell access.\n")
}

// SessionHandler is the gliderlabs/ssh entry point for every new
// session.
func (app *App) SessionHandler(s ssh.Session) {
	key, ok := s.Context().Value("PublicKey").(auth.PublicKey)
	if !ok {
		dieInvalidCommand(s)
		return
	}

	var clientIP string
	if raddr, ok := s.RemoteAddr().(*net.TCPAddr); ok && raddr != nil && raddr.IP != nil {
		clientIP = raddr.IP.String()
	}

	sessionID := gate.NewSessionID()
	sess := &Session{
		sess:       s,
		keyID:      key.ID,
		argv:       s.Command(),
		ErrWrapper: *auth.NewWrapper(config.GRPC.RepoPrefix, sessionID, config.GRPC.Port),
		LogMsg: logging.LogMsg{
			AccessType: "SSH",
			GL_ID:      gate.StrCat("key-", strconv.Itoa(int(key.ID))),
			Session:    sessionID,
			ClientIP:   clientIP,
			BeginTime:  time.Now(),
		},
	}

	app.dispatch(sess)
}

// dispatch routes the parsed command to its handler, logs the outcome
// and maps errors onto SSH exit codes.
func (app *App) dispatch(sess *Session) {
	s := sess.sess

	if len(sess.argv) == 0 {
		prompt(s)
		return
	}

	if len(sess.argv) == 1 {
		dieInvalidCommand(s)
		return
	}

	// accept both "git upload-pack ..." and "git-upload-pack ..."
	cmd := sess.argv[0]
	if cmd == "git" {
		cmd = gate.StrCat("git-", sess.argv[1])
		sess.argv = sess.argv[1:]
		sess.argv[0] = cmd
	}

	handler, ok := app.router[cmd]
	if !ok {
		sess.LogMsg.ResponseCode = statusDenied
		sess.LogMsg.ErrorMsg = gate.StrCat("Illegal instruction: [", s.RawCommand(), "]")
		logger.ErrorWithFormat(sess.LogMsg)
		dieInvalidCommand(s)
		return
	}

	// only the dedicated git user may run git commands
	if !sess.isGitUser() {
		sess.denyUser()
		s.Exit(statusDenied)
		return
	}

	begin := time.Now().UnixNano()
	exitCode, err := handler(sess)

	defer func() {
		sess.LogMsg.ResponseCode = exitCode
		sess.LogMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000

		logger.AccessWithFormat(sess.LogMsg)

		if err != nil {
			sess.LogMsg.ErrorMsg = err.Error()
			logger.ErrorWithFormat(sess.LogMsg)
		}
	}()

	if err != nil && exitCode == statusNotice {
		clientErr := err
		if os.IsTimeout(err) {
			clientErr = errors.New("Request timeout")
		}
		sess.writeStderr(sess.ErrWrapper.Sanitize(clientErr))
	}

	if exitCode != statusOK {
		_ = s.Exit(exitCode)
	}
}

// PublicKeyHandler authenticates the presented SSH key against the
// auth server's authorized_keys endpoint.
func (app *App) PublicKeyHandler(ctx ssh.Context, key ssh.PublicKey) bool {
	keyCtx := auth.DecodePublicKey(config.App.AuthServer, UA, config.App.InternalToken, key)
	publicKey, err := keyCtx.AuthKey()
	if err == nil {
		ctx.SetValue("PublicKey", *publicKey)
		return true
	}

	if err != auth.ErrPublicKeyNotFound {
		logger.ErrorWithFormat(logging.LogMsg{
			AccessType: "SSH",
			ErrorMsg:   fmt.Sprintf("Authorize key err: %s", err.Error()),
		})
	}
	return false
}

// lfsAuthenticate answers `git-lfs-authenticate <repo> upload|download`.
func (app *App) lfsAuthenticate(sess *Session) (int, error) {
	sess.LogMsg.Operate = "lfs-auth"

	lfsCtx, err := auth.DecodeSSHLFSAuth(config.LFS.AuthServer, UA, config.App.InternalToken, sess.argv, sess.keyID)
	if err != nil {
		return statusNotice, err
	}

	sess.LogMsg.Pwn = lfsCtx.Path
	sess.LogMsg.Operate = fmt.Sprintf("lfs-auth-%s", lfsCtx.Action)

	result, err := lfsCtx.AuthLFS()
	if err != nil {
		return statusNotice, fmt.Errorf("LFS auth error: %s", err.Error())
	}

	if len(result.Token) == 0 {
		return statusNotice, fmt.Errorf("Permission to '%s' denied\nMessage: %s", lfsCtx.Path, result.Message)
	}

	response := &LFSAuthorization{
		ExpiresAt: result.ExpiresAt,
		Header:    Header{Authorization: result.Token},
	}

	// doc: https://github.com/git-lfs/git-lfs/issues/4173
	if len(config.LFS.BaseURL) > 0 {
		response.Href = gate.StrCat(config.LFS.BaseURL, "/", lfsCtx.Path, ".git/info/lfs")
	}

	if err := json.NewEncoder(sess.sess).Encode(response); err != nil {
		return statusNotice, fmt.Errorf("Internal server error[Encode json]: %s", err.Error())
	}

	return statusOK, nil
}

// uploadPack answers `git-upload-pack <repo>`: clone / fetch.
func (app *App) uploadPack(sess *Session) (int, error) {
	sess.LogMsg.Operate = "upload-pack"
	return app.runGitCommand(sess, auth.DecodeSSHUploadPack, app.streamUploadPack)
}

// receivePack answers `git-receive-pack <repo>`: push.
func (app *App) receivePack(sess *Session) (int, error) {
	sess.LogMsg.Operate = "receive-pack"
	return app.runGitCommand(sess, auth.DecodeSSHReceivePack, app.streamReceivePack)
}

// uploadArchive answers `git-upload-archive <repo>`.
func (app *App) uploadArchive(sess *Session) (int, error) {
	sess.LogMsg.Operate = "upload-archive"
	return app.runGitCommand(sess, auth.DecodeSSHUploadArchive, app.streamUploadArchive)
}

// runGitCommand authenticates one git SSH command and hands it to the
// matching gitaly streaming handler.
func (app *App) runGitCommand(sess *Session,
	decode func(authServer, ua, internalToken string, argv []string, kid int64) (*auth.AccessContext, error),
	stream func(*Session, *TransportContext) (int, error)) (int, error) {

	authCtx, err := decode(config.App.AuthServer, UA, config.App.InternalToken, sess.argv, sess.keyID)
	if err != nil {
		return statusNotice, err
	}

	sess.LogMsg.Pwn = authCtx.PathNode

	transport, err := authorizeAndBuild(authCtx, sess)
	if err != nil {
		return statusNotice, fmt.Errorf("Auth error: %s", err.Error())
	}

	return stream(sess, transport)
}

// handleStatus answers the token-protected `status` health check.
func (app *App) handleStatus(sess *Session) (int, error) {
	sess.LogMsg.Operate = "health-check"

	if len(sess.argv) < 2 {
		return statusNotice, errors.New("Permission denied")
	}
	if len(config.App.StatusToken) == 0 {
		return statusNotice, errors.New("Permission denied")
	}
	if config.App.StatusToken != sess.argv[1] {
		return statusNotice, errors.New("Permission denied")
	}

	_, _ = sess.sess.Write([]byte("Metrics moved to Prometheus service"))

	return statusOK, nil
}
