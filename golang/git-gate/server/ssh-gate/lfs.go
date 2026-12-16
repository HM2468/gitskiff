package main

import (
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"

	internalauth "gitskiff.dev/internalauth"

	"gitgate/internal/auth"
	"gitgate/internal/gate"
)

// lfsUpgradeProtocol is the Upgrade token lfsd switches to for a
// git-lfs-transfer session.
const lfsUpgradeProtocol = "git-lfs-transfer"

// lfsTransfer answers `git-lfs-transfer <repo> upload|download`, the
// pure-SSH LFS protocol of git-lfs 3.0+. After authorizing the key like a
// push (upload) or clone (download), it opens a signed HTTP Upgrade
// connection to lfsd and pipes the SSH channel through it; lfsd speaks the
// protocol itself.
func (app *App) lfsTransfer(sess *Session) (int, error) {
	sess.LogMsg.Operate = "lfs-transfer"

	if len(config.LFS.Server) == 0 {
		return statusNotice, errors.New("Git LFS over SSH is not enabled on this server")
	}

	authCtx, err := auth.DecodeSSHLFSTransfer(config.App.AuthServer, UA, config.App.InternalToken, sess.argv, sess.keyID)
	if err != nil {
		return statusNotice, err
	}
	operation := sess.argv[2]
	sess.LogMsg.Pwn = authCtx.PathNode
	sess.LogMsg.Operate = gate.StrCat("lfs-transfer-", operation)

	result, err := authorize(authCtx, sess)
	if err != nil {
		return statusNotice, fmt.Errorf("Auth error: %s", err.Error())
	}
	// The repository id of the answer names the repository to lfsd, which
	// keys its links by it rather than by the client's owner/repo path.
	if result.ProjectID <= 0 {
		return statusNotice, errors.New("Auth error: authorize response carries no repository id")
	}

	conn, err := openLFSTransfer(sess, result.ProjectID, operation)
	if err != nil {
		return statusNotice, fmt.Errorf("LFS server error: %s", err.Error())
	}
	defer conn.Close()

	// The client ends the session with "quit" and lfsd then closes the
	// stream; if the client goes away first, closing conn ends lfsd's side.
	go func() {
		_, _ = io.Copy(conn, sess.sess)
		_ = conn.Close()
	}()
	if _, err := io.Copy(sess.sess, conn); err != nil && !errors.Is(err, net.ErrClosed) {
		return statusNotice, fmt.Errorf("LFS transfer error: %s", err.Error())
	}
	return statusOK, nil
}

// openLFSTransfer asks lfsd to switch a connection to git-lfs-transfer for
// the authorized repository id and returns the raw stream.
func openLFSTransfer(sess *Session, repoID int, operation string) (io.ReadWriteCloser, error) {
	endpoint := gate.StrCat(strings.TrimSuffix(config.LFS.Server, "/"), "/internal/transfer/", strconv.Itoa(repoID),
		"?operation=", url.QueryEscape(operation))
	req, err := http.NewRequestWithContext(sess.sess.Context(), http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", UA)
	req.Header.Set("Connection", "Upgrade")
	req.Header.Set("Upgrade", lfsUpgradeProtocol)
	internalauth.SignRequest(req, config.App.InternalToken, nil)

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusSwitchingProtocols {
		_ = resp.Body.Close()
		return nil, fmt.Errorf("unexpected status %d", resp.StatusCode)
	}
	conn, ok := resp.Body.(io.ReadWriteCloser)
	if !ok {
		_ = resp.Body.Close()
		return nil, errors.New("upgraded connection is not writable")
	}
	return conn, nil
}
