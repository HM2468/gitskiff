package transfer

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"gitskiff.dev/lfsd/internal/logx"
)

// memStore keeps objects in memory and checks uploads against their oid.
type memStore struct {
	objects map[string][]byte
}

func (m *memStore) Batch(_ context.Context, op Operation, objects []Object) ([]Action, error) {
	actions := make([]Action, len(objects))
	for i, o := range objects {
		_, ok := m.objects[o.OID]
		switch {
		case op == OperationUpload && ok:
			actions[i] = ActionNoop
		case op == OperationUpload:
			actions[i] = ActionUpload
		case !ok:
			return nil, NewError(statusNotFound, "object %s does not exist", o.OID)
		default:
			actions[i] = ActionDownload
		}
	}
	return actions, nil
}

func (m *memStore) Put(_ context.Context, oid string, size int64, r io.Reader) error {
	data, err := io.ReadAll(r)
	if err != nil {
		return err
	}
	if int64(len(data)) != size || oidOf(data) != oid {
		return NewError(422, "content does not match oid and size")
	}
	m.objects[oid] = data
	return nil
}

func (m *memStore) Verify(_ context.Context, oid string, size int64) error {
	data, ok := m.objects[oid]
	if !ok || int64(len(data)) != size {
		return NewError(statusNotFound, "object does not exist")
	}
	return nil
}

func (m *memStore) Get(_ context.Context, oid string) (io.ReadCloser, int64, error) {
	data, ok := m.objects[oid]
	if !ok {
		return nil, 0, NewError(statusNotFound, "object does not exist")
	}
	return io.NopCloser(bytes.NewReader(data)), int64(len(data)), nil
}

func oidOf(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

// client drives a session the way the git-lfs SSH adapter does.
type client struct {
	t  *testing.T
	pl *pktline
}

func startSession(t *testing.T, op Operation, store Store) *client {
	t.Helper()
	server, conn := net.Pipe()
	done := make(chan error, 1)
	go func() {
		done <- Serve(context.Background(), logx.NewNoopLogger(), server, op, store)
		_ = server.Close()
	}()
	t.Cleanup(func() {
		_ = conn.Close()
		<-done //nolint:errcheck // only waits for the server goroutine to end
	})

	c := &client{t: t, pl: newPktline(conn, conn)}
	caps, err := c.pl.readList()
	require.NoError(t, err)
	assert.Contains(t, caps, "version=1")
	assert.NotContains(t, caps, "locking")

	c.send("version 1", nil, nil)
	status, _, _ := c.readLines()
	require.Equal(t, 200, status)
	return c
}

// send writes a command with its args, then either lines (text) or data
// after a delim; with neither the request ends at the args.
func (c *client) send(command string, args []string, lines []string, data ...[]byte) {
	c.t.Helper()
	require.NoError(c.t, c.pl.writeText(command))
	for _, a := range args {
		require.NoError(c.t, c.pl.writeText(a))
	}
	if lines != nil || data != nil {
		require.NoError(c.t, c.pl.writeDelim())
		for _, l := range lines {
			require.NoError(c.t, c.pl.writeText(l))
		}
		for _, d := range data {
			_, err := c.pl.Write(d)
			require.NoError(c.t, err)
		}
	}
	require.NoError(c.t, c.pl.writeFlush())
	require.NoError(c.t, c.pl.flush())
}

func (c *client) readStatus() int {
	c.t.Helper()
	line, kind, err := c.pl.readText()
	require.NoError(c.t, err)
	require.Equal(c.t, packetData, kind)
	var status int
	_, err = fmt.Sscanf(line, "status %d", &status)
	require.NoError(c.t, err, "status line %q", line)
	return status
}

// readLines reads a response shaped status, args, [delim, lines], flush.
func (c *client) readLines() (int, []string, []string) {
	c.t.Helper()
	status := c.readStatus()
	args, end, err := c.pl.readArgs()
	require.NoError(c.t, err)
	if end == packetFlush {
		return status, args, nil
	}
	lines, err := c.pl.readList()
	require.NoError(c.t, err)
	return status, args, lines
}

// readData reads a get-object response: status, args, delim, data, flush.
func (c *client) readData() (int, []string, []byte) {
	c.t.Helper()
	status := c.readStatus()
	args, end, err := c.pl.readArgs()
	require.NoError(c.t, err)
	require.Equal(c.t, packetDelim, end, "data responses always carry a delim")
	data, err := io.ReadAll(&dataReader{pl: c.pl})
	require.NoError(c.t, err)
	return status, args, data
}

func TestUploadSession(t *testing.T) {
	store := &memStore{objects: map[string][]byte{}}
	existing := []byte("already stored")
	store.objects[oidOf(existing)] = existing
	// Larger than one packet, so the data spans several pkt-lines
	content := bytes.Repeat([]byte("lfs object "), 10_000)
	oid := oidOf(content)

	c := startSession(t, OperationUpload, store)

	c.send("batch", []string{"transfer=ssh", "hash-algo=sha256", "refname=refs/heads/main"}, []string{
		fmt.Sprintf("%s %d", oid, len(content)),
		fmt.Sprintf("%s %d", oidOf(existing), len(existing)),
	})
	status, args, lines := c.readLines()
	assert.Equal(t, 200, status)
	assert.Equal(t, []string{"hash-algo=sha256"}, args)
	assert.Equal(t, []string{
		fmt.Sprintf("%s %d upload", oid, len(content)),
		fmt.Sprintf("%s %d noop", oidOf(existing), len(existing)),
	}, lines)

	c.send("put-object "+oid, []string{fmt.Sprintf("size=%d", len(content))}, nil, content)
	status, _, _ = c.readLines()
	assert.Equal(t, 200, status)
	assert.Equal(t, content, store.objects[oid])

	c.send("verify-object "+oid, []string{fmt.Sprintf("size=%d", len(content))}, nil)
	status, _, _ = c.readLines()
	assert.Equal(t, 200, status)

	// A rejected upload reports the store's status and keeps the stream usable
	c.send("put-object "+oid, []string{"size=3"}, nil, []byte("bad"))
	status, _, lines = c.readLines()
	assert.Equal(t, 422, status)
	assert.Equal(t, []string{"content does not match oid and size"}, lines)

	c.send("get-object "+oid, nil, nil)
	status, _, lines = c.readLines()
	assert.Equal(t, 403, status, "upload sessions cannot download")
	assert.Len(t, lines, 1)

	c.send("list-lock", []string{"limit=100"}, nil)
	status, _, lines = c.readLines()
	assert.Equal(t, 200, status)
	assert.Empty(t, lines)

	c.send("lock", []string{"path=a.bin"}, nil)
	status, _, _ = c.readLines()
	assert.Equal(t, 501, status)

	c.send("quit", nil, nil)
	status, _, _ = c.readLines()
	assert.Equal(t, 200, status)
}

func TestDownloadSession(t *testing.T) {
	content := []byte("downloadable")
	oid := oidOf(content)
	missing := oidOf([]byte("missing"))
	store := &memStore{objects: map[string][]byte{oid: content}}

	c := startSession(t, OperationDownload, store)

	c.send("batch", []string{"transfer=ssh"}, []string{fmt.Sprintf("%s %d", oid, len(content))})
	status, _, lines := c.readLines()
	assert.Equal(t, 200, status)
	assert.Equal(t, []string{fmt.Sprintf("%s %d download", oid, len(content))}, lines)

	c.send("batch", nil, []string{fmt.Sprintf("%s 7", missing)})
	status, _, lines = c.readLines()
	assert.Equal(t, 404, status)
	assert.Equal(t, []string{fmt.Sprintf("object %s does not exist", missing)}, lines)

	c.send("get-object "+oid, []string{fmt.Sprintf("size=%d", len(content))}, nil)
	status, args, data := c.readData()
	assert.Equal(t, 200, status)
	assert.Equal(t, []string{fmt.Sprintf("size=%d", len(content))}, args)
	assert.Equal(t, content, data)

	c.send("get-object "+missing, nil, nil)
	status, _, data = c.readData()
	assert.Equal(t, 404, status)
	assert.Equal(t, "object does not exist\n", string(data))

	c.send("put-object "+oid, []string{"size=1"}, nil, []byte("x"))
	status, _, _ = c.readLines()
	assert.Equal(t, 403, status, "download sessions cannot upload")

	c.send("batch", []string{"hash-algo=sha512"}, []string{})
	status, _, _ = c.readLines()
	assert.Equal(t, 400, status)

	c.send("frobnicate", []string{"x=1"}, nil, []byte("ignored"))
	status, _, _ = c.readLines()
	assert.Equal(t, 400, status)

	c.send("quit", nil, nil)
	status, _, _ = c.readLines()
	assert.Equal(t, 200, status)
}
