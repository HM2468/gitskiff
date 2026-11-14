package catfile

import (
	"bufio"
	"bytes"
	"io"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestRequestQueueOutstandingAfterConsumedObject(t *testing.T) {
	q := &requestQueue{currentObject: &Object{}, outstandingRequests: 1}
	require.True(t, q.isDirty(), "a consumed object must not hide pending replies")
}

func TestRequestQueueFailedInfoPoisonsReader(t *testing.T) {
	for _, response := range []string{"", "malformed\x00"} {
		q := &requestQueue{outstandingRequests: 1, nulTerminated: true, stdout: bufio.NewReader(strings.NewReader(response))}
		_, err := q.ReadInfo()
		require.Error(t, err)
		require.True(t, q.isDirty(), "failed response must never enter the cache")
	}
}

func TestRequestQueueBlockedReadDoesNotHoldObjectLock(t *testing.T) {
	r, w := io.Pipe()
	q := &requestQueue{outstandingRequests: 1, isObjectQueue: true, stdout: bufio.NewReader(r)}
	done := make(chan struct{})
	go func() { defer close(done); _, _ = q.ReadObject() }()
	t.Cleanup(func() { _ = w.Close(); _ = r.Close(); <-done })
	require.Eventually(t, func() bool { return atomic.LoadInt32(&q.isReadingObject) == 1 }, time.Second, time.Millisecond)
	deadline := time.After(time.Second)
	lockDone := make(chan struct{})
	go func() { q.isDirty(); q.close(); close(lockDone) }()
	select {
	case <-lockDone:
	case <-deadline:
		t.Fatal("dirty check or close blocked behind response I/O")
	}
}

func TestParseObjectInfoModernMissingResponses(t *testing.T) {
	for _, suffix := range []string{"missing", "submodule", "ambiguous"} {
		info, err := parseObjectInfo(bufio.NewReader(strings.NewReader("HEAD:path\nname "+suffix+"\x00")), 0)
		require.Nil(t, info)
		require.Equal(t, NotFoundError{Revision: "HEAD:path\nname"}, err)
	}
}

func TestRequestQueueRejectsNULWithoutWriting(t *testing.T) {
	var input bytes.Buffer
	q := &requestQueue{stdin: bufio.NewWriter(&input), nulTerminated: true}
	require.Error(t, q.RequestRevision(git.Revision("HEAD\x00HEAD")))
	require.False(t, q.isDirty())
	require.Empty(t, input.String())
}

func TestObjectReadersNewlinePath(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, repo, path := testcfg.BuildWithRepo(t)
	blob := gittest.WriteBlob(t, cfg, path, []byte("newline content"))
	tree := gittest.WriteTree(t, cfg, path, []gittest.TreeEntry{{Path: "line\nbreak", Mode: "100644", OID: blob}})
	revision := git.Revision(tree.String() + ":line\nbreak")
	reader, err := newObjectReader(ctx, newRepoExecutor(t, cfg, repo), nil)
	require.NoError(t, err)
	object, err := reader.Object(ctx, revision)
	require.NoError(t, err)
	data, err := io.ReadAll(object)
	require.NoError(t, err)
	require.Equal(t, "newline content", string(data))
	infoReader, err := newObjectInfoReader(ctx, newRepoExecutor(t, cfg, repo), nil)
	require.NoError(t, err)
	info, err := infoReader.Info(ctx, revision)
	require.NoError(t, err)
	require.Equal(t, blob, info.Oid)
}
