package main

import (
	"bufio"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/flamego/flamego"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"gitskiff.dev/lfsd/internal/logx"
)

// The capability advertisement must reach the client right after the 101:
// writes on the hijacked connection may not stay in a buffer nobody flushes.
func TestServeTransferUpgradeAdvertisesCapabilities(t *testing.T) {
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	f.Get("/internal/transfer/{rid}", serveTransfer(nil, nil, 0))
	srv := httptest.NewServer(f)
	defer srv.Close()

	req, err := http.NewRequest(http.MethodGet, srv.URL+"/internal/transfer/12?operation=upload", nil)
	require.NoError(t, err)
	req.Header.Set("Connection", "Upgrade")
	req.Header.Set("Upgrade", upgradeProtocol)
	resp, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	defer func() { _ = resp.Body.Close() }()
	require.Equal(t, http.StatusSwitchingProtocols, resp.StatusCode)

	conn, ok := resp.Body.(io.ReadWriteCloser)
	require.True(t, ok)
	pl := bufio.NewReader(conn)
	line, err := pl.ReadString('\n')
	require.NoError(t, err)
	assert.Equal(t, "000eversion=1\n", line)

	flush := make([]byte, 4)
	_, err = io.ReadFull(pl, flush)
	require.NoError(t, err)
	assert.Equal(t, "0000", string(flush))

	_, err = conn.Write([]byte("0009quit\n0000"))
	require.NoError(t, err)
	status, err := pl.ReadString('\n')
	require.NoError(t, err)
	assert.Equal(t, "000fstatus 200\n", status)
}

func TestServeTransferRequiresUpgrade(t *testing.T) {
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	f.Get("/internal/transfer/{rid}", serveTransfer(nil, nil, 0))
	srv := httptest.NewServer(f)
	defer srv.Close()

	resp, err := http.Get(srv.URL + "/internal/transfer/12?operation=upload")
	require.NoError(t, err)
	_ = resp.Body.Close()
	assert.Equal(t, http.StatusUpgradeRequired, resp.StatusCode)
}

// The repository id ssh-gate put in the path identifies the repository;
// anything but a positive integer is refused before the connection is
// touched.
func TestServeTransferRequiresRepositoryID(t *testing.T) {
	f := flamego.New()
	f.Map(logx.NewNoopLogger())
	f.Get("/internal/transfer/{rid}", serveTransfer(nil, nil, 0))
	srv := httptest.NewServer(f)
	defer srv.Close()

	for _, rid := range []string{"owner", "0", "-1", "12x"} {
		resp, err := http.Get(srv.URL + "/internal/transfer/" + rid + "?operation=upload")
		require.NoError(t, err)
		_ = resp.Body.Close()
		assert.Equal(t, http.StatusBadRequest, resp.StatusCode, "rid %q", rid)
	}
}
