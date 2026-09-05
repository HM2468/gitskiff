package main

import (
	"strings"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
	"gitskiff.dev/gitaly/v15/client"
	"gitgate/internal/logging"
	"github.com/gliderlabs/ssh"
)

// Session carries one SSH connection's state through command
// dispatch: the raw session, parsed argv, key id and the log/wrapper
// pair used for every handler.
type Session struct {
	sess       ssh.Session
	argv       []string
	keyID      int64
	ErrWrapper auth.Wrapper
	LogMsg     logging.LogMsg
}

// isGitUser reports whether the SSH login user is the dedicated git
// user; only that user may run git commands.
func (sess *Session) isGitUser() bool {
	return sess.sess.User() == config.App.User
}

// denyUser writes a permission-denied message to the client.
func (sess *Session) denyUser() {
	sess.writeStderr("Permission denied, user: '", sess.sess.User(), "'\n")
}

// env looks up a variable in the session environment.
func (sess *Session) env(key string) string {
	prefix := key + "="
	kl := len(prefix)
	for _, str := range sess.sess.Environ() {
		if kl >= len(str) {
			continue
		}
		if strings.HasPrefix(str, prefix) {
			return str[kl:]
		}
	}
	return ""
}

// writeStderr writes the given parts (plus a newline) to the client's
// stderr channel.
func (sess *Session) writeStderr(parts ...string) {
	_, _ = sess.sess.Stderr().Write(gate.ByteCat(parts...))
	_, _ = sess.sess.Stderr().Write([]byte("\n"))
}

// commandHandler handles one dispatched SSH command.
type commandHandler func(sess *Session) (int, error)

// App owns the command router and the gitaly connection pool.
type App struct {
	router   map[string]commandHandler
	grpcPool *client.Pool
}

// NewApp builds the command router.
func NewApp() *App {
	app := &App{
		router:   make(map[string]commandHandler),
		grpcPool: client.NewPool(),
	}

	app.router["git-lfs-authenticate"] = app.lfsAuthenticate
	app.router["git-upload-pack"] = app.uploadPack
	app.router["git-receive-pack"] = app.receivePack
	app.router["git-upload-archive"] = app.uploadArchive
	app.router["status"] = app.handleStatus

	return app
}
