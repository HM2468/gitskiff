package repository

import (
	"os"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/backup"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testserver"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// TestBackupChain_restoreAppliesDeletedRefs restores a chain whose increment
// deleted a branch and a tag onto a storage where the repository does not
// exist, as in a disaster recovery. The restore goes through the bundles,
// which only add and move refs, so the refs must afterwards be reset to those
// of the latest step or the deleted refs come back.
func TestBackupChain_restoreAppliesDeletedRefs(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)

	backupSink, err := backup.ResolveSink(ctx, testhelper.TempDir(t))
	require.NoError(t, err)
	backupLocator, err := backup.ResolveLocator("pointer", backupSink)
	require.NoError(t, err)

	cfg, client := setupRepositoryServiceWithoutRepo(t,
		testserver.WithBackupSink(backupSink),
		testserver.WithBackupLocator(backupLocator),
	)

	repo, repoPath := gittest.CreateRepository(t, ctx, cfg)
	main := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch))
	feature := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("feature"), gittest.WithParents(main))
	gittest.WriteTag(t, cfg, repoPath, "v1.0.0", feature.Revision())

	_, err = client.BackupRepository(ctx, &gitalypb.BackupRepositoryRequest{
		Repository: repo, VanityRepository: repo, BackupId: "full",
	})
	require.NoError(t, err)

	gittest.Exec(t, cfg, "-C", repoPath, "update-ref", "-d", "refs/heads/feature")
	gittest.Exec(t, cfg, "-C", repoPath, "update-ref", "-d", "refs/tags/v1.0.0")
	gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch), gittest.WithParents(main))
	expected := gittest.ChecksumRepo(t, cfg, repoPath)

	_, err = client.BackupRepository(ctx, &gitalypb.BackupRepositoryRequest{
		Repository: repo, VanityRepository: repo, BackupId: "increment", Incremental: true,
	})
	require.NoError(t, err)

	require.NoError(t, os.RemoveAll(repoPath))

	_, err = client.RestoreRepository(ctx, &gitalypb.RestoreRepositoryRequest{
		Repository: repo, VanityRepository: repo, AlwaysCreate: true,
	})
	require.NoError(t, err)
	require.Equal(t, expected.String(), gittest.ChecksumRepo(t, cfg, repoPath).String())
}
