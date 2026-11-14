package repository

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// writeTrashEntry creates a fake trash entry with the given name under the
// storage's trash/ directory.
func writeTrashEntry(t *testing.T, storagePath, name string) string {
	t.Helper()

	entryPath := filepath.Join(storagePath, "trash", name)
	require.NoError(t, os.MkdirAll(entryPath, 0o755))
	require.NoError(t, os.WriteFile(filepath.Join(entryPath, "config"), []byte{}, 0o644))
	return entryPath
}

func TestCleanupTrash(t *testing.T) {
	t.Parallel()

	cfg, client := setupRepositoryServiceWithoutRepo(t)
	ctx := testhelper.Context(t)

	storagePath := cfg.Storages[0].Path
	oldTime := time.Now().Add(-48 * time.Hour).Unix()
	newTime := time.Now().Unix()

	oldDel := writeTrashEntry(t, storagePath, fmt.Sprintf("deadbeef_%d.del", oldTime))
	newDel := writeTrashEntry(t, storagePath, fmt.Sprintf("cafef00d_%d.del", newTime))
	oldTrans := writeTrashEntry(t, storagePath, fmt.Sprintf("0badc0de_%d.trans", oldTime))
	unparseable := writeTrashEntry(t, storagePath, "not-a-trash-entry")
	untimestamped := writeTrashEntry(t, storagePath, "deadbeef_del")

	stream, err := client.CleanupTrash(ctx, &gitalypb.CleanupTrashRequest{
		StorageName:      cfg.Storages[0].Name,
		RetentionSeconds: 60 * 60,
	})
	require.NoError(t, err)

	var removed []string
	for {
		resp, err := stream.Recv()
		if err != nil {
			require.ErrorIs(t, err, io.EOF)
			break
		}
		removed = append(removed, resp.GetRelativePath())
	}

	require.ElementsMatch(t, []string{
		filepath.Join("trash", filepath.Base(oldDel)),
		filepath.Join("trash", filepath.Base(oldTrans)),
	}, removed)
	require.NoDirExists(t, oldDel)
	require.NoDirExists(t, oldTrans)
	// Fresh and unparseable entries are left alone.
	require.DirExists(t, newDel)
	require.DirExists(t, unparseable)
	require.DirExists(t, untimestamped)
}

func TestCleanupTrash_noTrashDirectory(t *testing.T) {
	t.Parallel()

	cfg, client := setupRepositoryServiceWithoutRepo(t)
	ctx := testhelper.Context(t)

	stream, err := client.CleanupTrash(ctx, &gitalypb.CleanupTrashRequest{
		StorageName:      cfg.Storages[0].Name,
		RetentionSeconds: 60 * 60,
	})
	require.NoError(t, err)

	_, err = stream.Recv()
	require.ErrorIs(t, err, io.EOF)
}

func TestCleanupTrash_validation(t *testing.T) {
	t.Parallel()

	cfg, client := setupRepositoryServiceWithoutRepo(t)
	ctx := testhelper.Context(t)

	for _, tc := range []struct {
		desc        string
		request     *gitalypb.CleanupTrashRequest
		expectedErr error
	}{
		{
			desc:        "empty storage name",
			request:     &gitalypb.CleanupTrashRequest{RetentionSeconds: 60},
			expectedErr: structerr.NewInvalidArgument("storage name is empty"),
		},
		{
			desc:        "negative retention seconds",
			request:     &gitalypb.CleanupTrashRequest{StorageName: cfg.Storages[0].Name, RetentionSeconds: -1},
			expectedErr: structerr.NewInvalidArgument("retention seconds must not be negative"),
		},
		{
			desc:        "unknown storage",
			request:     &gitalypb.CleanupTrashRequest{StorageName: "unknown-storage", RetentionSeconds: 60},
			expectedErr: structerr.NewInvalidArgument("%w", storage.ErrStorageNotFound),
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			stream, err := client.CleanupTrash(ctx, tc.request)
			require.NoError(t, err)

			_, err = stream.Recv()
			require.NotEqual(t, io.EOF, err)
			testhelper.RequireGrpcError(t, tc.expectedErr, err)
		})
	}
}
