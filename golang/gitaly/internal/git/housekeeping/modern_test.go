package housekeeping

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/stats"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestModernRepackingIntegrity(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	repo := localrepo.NewTestRepo(t, cfg, proto)
	commit := gittest.WriteCommit(t, cfg, path, gittest.WithBranch("main"), gittest.WithTreeEntries(gittest.TreeEntry{Mode: "100644", Path: "file", Content: "reachable"}))
	// Unreachable objects must remain recoverable, even when older than a grace
	// period. This policy deliberately does not expire cruft during repacking.
	unreachable := gittest.WriteBlob(t, cfg, path, []byte("recover me"))
	objectPath := filepath.Join(path, "objects", unreachable.String()[:2], unreachable.String()[2:])
	old := time.Date(2000, 1, 1, 0, 0, 0, 0, time.UTC)
	require.NoError(t, os.Chtimes(objectPath, old, old))
	full := RepackObjectsConfig{FullRepack: true, Cruft: true, WriteMultiPackIndex: true, WriteBitmap: true}
	require.NoError(t, RepackObjects(ctx, repo, full))
	cruft, err := filepath.Glob(filepath.Join(path, "objects/pack/*.mtimes"))
	require.NoError(t, err)
	require.NotEmpty(t, cruft)
	for i := 0; i < 3; i++ {
		gittest.WriteBlob(t, cfg, path, bytes.Repeat([]byte{byte(i)}, 8192))
		require.NoError(t, RepackObjects(ctx, repo, RepackObjectsConfig{Geometric: true, WriteMultiPackIndex: true, WriteBitmap: true}))
		hasBitmap, err := stats.HasBitmap(path)
		require.NoError(t, err)
		require.True(t, hasBitmap, "geometric maintenance must retain bitmap coverage")
		require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "multi-pack-index", Action: "verify"}))
		require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "fsck", Flags: []gitcmd.Option{gitcmd.Flag{Name: "--full"}}}))
		require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "cat-file", Flags: []gitcmd.Option{gitcmd.Flag{Name: "-e"}}, Args: []string{unreachable.String()}}))
	}
	// Restore the retained object into a ref and verify a normal clone contains it.
	require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "update-ref", Args: []string{"refs/tags/recovered", unreachable.String()}}))
	clone := filepath.Join(t.TempDir(), "restore.git")
	require.NoError(t, gittest.NewCommand(t, cfg, "clone", "--mirror", "--no-local", path, clone).Run())
	require.NoError(t, gittest.NewCommand(t, cfg, "-C", clone, "fsck", "--full").Run())
	require.NoError(t, gittest.NewCommand(t, cfg, "-C", clone, "cat-file", "-e", commit.String()).Run())
	require.NoError(t, gittest.NewCommand(t, cfg, "-C", clone, "cat-file", "-e", unreachable.String()).Run())
	canceled, cancel := context.WithCancel(ctx)
	cancel()
	require.Error(t, RepackObjects(canceled, repo, full))
	require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "fsck", Flags: []gitcmd.Option{gitcmd.Flag{Name: "--full"}}}))
}

func TestModernRepackingAlternates(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	_, poolPath := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	shared := gittest.WriteCommit(t, cfg, poolPath, gittest.WithBranch("main"))
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	require.NoError(t, os.WriteFile(filepath.Join(path, "objects/info/alternates"), []byte(filepath.Join(poolPath, "objects")+"\n"), 0o644))
	repo := localrepo.NewTestRepo(t, cfg, proto)
	gittest.Exec(t, cfg, "-C", path, "update-ref", "refs/heads/main", shared.String())
	gittest.WriteCommit(t, cfg, path, gittest.WithBranch("local"), gittest.WithParents(shared), gittest.WithMessage("local"))
	for _, cfg := range []RepackObjectsConfig{
		{FullRepack: true, Cruft: true, WriteMultiPackIndex: true},
		{Geometric: true, WriteMultiPackIndex: true},
	} {
		require.NoError(t, RepackObjects(ctx, repo, cfg))
		require.NoError(t, repo.ExecAndWait(ctx, gitcmd.Command{Name: "fsck", Flags: []gitcmd.Option{gitcmd.Flag{Name: "--full"}}}))
	}
	indexes, err := filepath.Glob(filepath.Join(path, "objects/pack/*.idx"))
	require.NoError(t, err)
	for _, index := range indexes {
		output := gittest.Exec(t, cfg, "verify-pack", "-v", index)
		require.False(t, strings.Contains(string(output), shared.String()), "alternate objects must not be copied into local packs")
	}
}

func TestModernRepackingInvalidConfiguration(t *testing.T) {
	for _, cfg := range []RepackObjectsConfig{
		{Geometric: true, FullRepack: true}, {Cruft: true}, {WriteBitmap: true},
	} {
		require.Error(t, RepackObjects(context.Background(), nil, cfg))
	}
}
