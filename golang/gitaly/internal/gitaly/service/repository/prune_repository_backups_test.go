package repository

import (
	"context"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/backup"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testserver"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gocloud.dev/blob"
	"google.golang.org/grpc/codes"
)

type pruneSetup struct {
	cfg        config.Cfg
	client     gitalypb.RepositoryServiceClient
	repo       *gitalypb.Repository
	repoPath   string
	backupRoot string
	backup     func(t *testing.T, id string, incremental bool)
	files      func(t *testing.T) []string
}

// setupPrune builds a repository with a pointer-layout backup chain "full-1",
// "inc-2" and a second full backup "full-3", which is the latest.
func setupPrune(t *testing.T, ctx context.Context) pruneSetup {
	t.Helper()

	backupRoot := testhelper.TempDir(t)
	backupSink, err := backup.ResolveSink(ctx, backupRoot)
	require.NoError(t, err)
	backupLocator, err := backup.ResolveLocator("pointer", backupSink)
	require.NoError(t, err)

	cfg, client := setupRepositoryServiceWithoutRepo(t,
		testserver.WithBackupSink(backupSink),
		testserver.WithBackupLocator(backupLocator),
	)
	repo, repoPath := gittest.CreateRepository(t, ctx, cfg)

	s := pruneSetup{cfg: cfg, client: client, repo: repo, repoPath: repoPath, backupRoot: backupRoot}
	s.backup = func(t *testing.T, id string, incremental bool) {
		_, err := client.BackupRepository(ctx, &gitalypb.BackupRepositoryRequest{
			Repository: repo, VanityRepository: repo, BackupId: id, Incremental: incremental,
		})
		require.NoError(t, err)
	}
	s.files = func(t *testing.T) []string {
		var files []string
		require.NoError(t, filepath.WalkDir(backupRoot, func(p string, d os.DirEntry, err error) error {
			if err == nil && !d.IsDir() {
				files = append(files, strings.TrimPrefix(p, backupRoot+"/"))
			}
			return err
		}))
		sort.Strings(files)
		return files
	}

	main := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch))
	s.backup(t, "full-1", false)
	gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch), gittest.WithParents(main))
	s.backup(t, "inc-2", true)
	s.backup(t, "full-3", false)

	return s
}

func (s pruneSetup) backupDir() string {
	return strings.TrimSuffix(s.repo.GetRelativePath(), ".git")
}

func (s pruneSetup) manifestDir() string {
	return filepath.Join("manifests", s.repo.GetStorageName(), s.repo.GetRelativePath())
}

func TestPruneRepositoryBackups_keepsOnlyTheLatestChain(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)
	s := setupPrune(t, ctx)

	// A failed full backup leaves a directory that LATEST does not point to.
	failed := filepath.Join(s.backupRoot, s.backupDir(), "full-4", "001.bundle")
	require.NoError(t, os.MkdirAll(filepath.Dir(failed), 0o755))
	require.NoError(t, os.WriteFile(failed, []byte("partial"), 0o644))

	response, err := s.client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: s.repo, KeepBackupId: "full-3",
	})
	require.NoError(t, err)
	require.Positive(t, response.GetDeletedObjects())
	require.Positive(t, response.GetDeletedBytes())

	require.Equal(t, []string{
		filepath.Join(s.manifestDir(), "+latest.toml"),
		filepath.Join(s.manifestDir(), "full-3.toml"),
		filepath.Join(s.backupDir(), "LATEST"),
		filepath.Join(s.backupDir(), "full-3", "001.bundle"),
		filepath.Join(s.backupDir(), "full-3", "001.refs"),
		filepath.Join(s.backupDir(), "full-3", "LATEST"),
	}, s.files(t))

	// Pruning again finds nothing left to delete.
	response, err = s.client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: s.repo, KeepBackupId: "full-3",
	})
	require.NoError(t, err)
	require.Zero(t, response.GetDeletedObjects())

	// The kept chain still restores the repository.
	expected := gittest.ChecksumRepo(t, s.cfg, s.repoPath)
	require.NoError(t, os.RemoveAll(s.repoPath))
	_, err = s.client.RestoreRepository(ctx, &gitalypb.RestoreRepositoryRequest{
		Repository: s.repo, VanityRepository: s.repo, AlwaysCreate: true,
	})
	require.NoError(t, err)
	require.Equal(t, expected.String(), gittest.ChecksumRepo(t, s.cfg, s.repoPath).String())
}

func TestPruneRepositoryBackups_keepsIncrementsOfTheLatestChain(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)
	s := setupPrune(t, ctx)
	s.backup(t, "inc-4", true)

	_, err := s.client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: s.repo, KeepBackupId: "full-3",
	})
	require.NoError(t, err)

	files := s.files(t)
	require.Contains(t, files, filepath.Join(s.manifestDir(), "inc-4.toml"))
	require.Contains(t, files, filepath.Join(s.backupDir(), "full-3", "002.refs"))
	require.NotContains(t, files, filepath.Join(s.backupDir(), "full-1", "001.refs"))
}

func TestPruneRepositoryBackups_rejects(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)

	for _, tc := range []struct {
		desc    string
		corrupt func(t *testing.T, s pruneSetup)
		keep    string
	}{
		{desc: "kept backup is not the latest", keep: "full-1"},
		{
			desc: "refs of the kept backup are missing", keep: "full-3",
			corrupt: func(t *testing.T, s pruneSetup) {
				require.NoError(t, os.Remove(filepath.Join(s.backupRoot, s.backupDir(), "full-3", "001.refs")))
			},
		},
		{
			desc: "bundle of the kept backup is missing", keep: "full-3",
			corrupt: func(t *testing.T, s pruneSetup) {
				require.NoError(t, os.Remove(filepath.Join(s.backupRoot, s.backupDir(), "full-3", "001.bundle")))
			},
		},
		{
			desc: "latest manifest is missing", keep: "full-3",
			corrupt: func(t *testing.T, s pruneSetup) {
				require.NoError(t, os.Remove(filepath.Join(s.backupRoot, s.manifestDir(), "+latest.toml")))
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			t.Parallel()
			s := setupPrune(t, ctx)
			if tc.corrupt != nil {
				tc.corrupt(t, s)
			}
			before := s.files(t)

			_, err := s.client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
				Repository: s.repo, KeepBackupId: tc.keep,
			})
			testhelper.RequireGrpcCode(t, err, codes.FailedPrecondition)
			require.Equal(t, before, s.files(t), "nothing may be deleted")
		})
	}
}

func TestPruneRepositoryBackups_deleteAll(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)
	s := setupPrune(t, ctx)

	// The repository may already be gone: its backups are pruned after it was deleted.
	require.NoError(t, os.RemoveAll(s.repoPath))

	response, err := s.client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: s.repo, DeleteAll: true,
	})
	require.NoError(t, err)
	require.Positive(t, response.GetDeletedObjects())
	require.Empty(t, s.files(t))
}

func TestPruneRepositoryBackups_invalidArguments(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)
	s := setupPrune(t, ctx)

	for _, req := range []*gitalypb.PruneRepositoryBackupsRequest{
		{Repository: s.repo},
		{Repository: s.repo, KeepBackupId: "full-3", DeleteAll: true},
	} {
		_, err := s.client.PruneRepositoryBackups(ctx, req)
		testhelper.RequireGrpcError(t, structerr.NewInvalidArgument(
			"prune repository backups: exactly one of keep_backup_id and delete_all must be set"), err)
	}
}

func TestPruneRepositoryBackups_notConfigured(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)
	cfg, client := setupRepositoryServiceWithoutRepo(t)
	repo, _ := gittest.CreateRepository(t, ctx, cfg)

	_, err := client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: repo, DeleteAll: true,
	})
	testhelper.RequireGrpcCode(t, err, codes.FailedPrecondition)
}

// TestBackupChain_RealS3 runs the whole backup cycle against an S3-compatible
// storage: a full backup, an increment, a second full backup, pruning down to
// the latest chain, a restore onto a missing repository and deleting every
// backup. It is skipped unless GITALY_TEST_S3_URL names an existing bucket,
// for the local MinIO:
//
//	GITALY_TEST_S3_URL='s3://gitskiff-gitaly-backups?endpoint=http://localhost:9000&use_path_style=true' \
//	AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... \
//	go test ./internal/gitaly/service/repository/ -run RealS3
func TestBackupChain_RealS3(t *testing.T) {
	uri := os.Getenv("GITALY_TEST_S3_URL")
	if uri == "" {
		t.Skip("GITALY_TEST_S3_URL is not set")
	}
	disableS3KeepAlives(t)
	ctx := testhelper.Context(t)

	u, err := url.Parse(uri)
	require.NoError(t, err)
	q := u.Query()
	q.Set("prefix", fmt.Sprintf("gitaly-test-%d/", time.Now().UnixNano()))
	u.RawQuery = q.Encode()

	backupSink, err := backup.ResolveSink(ctx, u.String())
	require.NoError(t, err)
	backupLocator, err := backup.ResolveLocator("pointer", backupSink)
	require.NoError(t, err)
	listAll := func() []string {
		objects, err := backupSink.List(ctx, "")
		require.NoError(t, err)
		var paths []string
		for _, obj := range objects {
			paths = append(paths, obj.Path)
		}
		sort.Strings(paths)
		return paths
	}
	// Registered before the server, so it runs after the server has stopped.
	t.Cleanup(func() {
		for _, p := range listAll() {
			require.NoError(t, backupSink.Delete(context.Background(), p))
		}
		testhelper.MustClose(t, backupSink)
	})

	cfg, client := setupRepositoryServiceWithoutRepo(t,
		testserver.WithBackupSink(backupSink),
		testserver.WithBackupLocator(backupLocator),
	)
	repo, repoPath := gittest.CreateRepository(t, ctx, cfg)
	run := func(id string, incremental bool) {
		_, err := client.BackupRepository(ctx, &gitalypb.BackupRepositoryRequest{
			Repository: repo, VanityRepository: repo, BackupId: id, Incremental: incremental,
		})
		require.NoError(t, err)
	}

	main := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch))
	gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("feature"), gittest.WithParents(main))
	run("full-1", false)
	gittest.Exec(t, cfg, "-C", repoPath, "update-ref", "-d", "refs/heads/feature")
	gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch(git.DefaultBranch), gittest.WithParents(main))
	run("inc-2", true)
	run("full-3", false)
	expected := gittest.ChecksumRepo(t, cfg, repoPath)

	_, err = client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: repo, KeepBackupId: "full-3",
	})
	require.NoError(t, err)

	backupDir := strings.TrimSuffix(repo.GetRelativePath(), ".git")
	manifestDir := "manifests/" + repo.GetStorageName() + "/" + repo.GetRelativePath()
	require.Equal(t, []string{
		manifestDir + "/+latest.toml",
		manifestDir + "/full-3.toml",
		backupDir + "/LATEST",
		backupDir + "/full-3/001.bundle",
		backupDir + "/full-3/001.refs",
		backupDir + "/full-3/LATEST",
	}, listAll())

	require.NoError(t, os.RemoveAll(repoPath))
	_, err = client.RestoreRepository(ctx, &gitalypb.RestoreRepositoryRequest{
		Repository: repo, VanityRepository: repo, AlwaysCreate: true,
	})
	require.NoError(t, err)
	require.Equal(t, expected.String(), gittest.ChecksumRepo(t, cfg, repoPath).String())

	_, err = client.PruneRepositoryBackups(ctx, &gitalypb.PruneRepositoryBackupsRequest{
		Repository: repo, DeleteAll: true,
	})
	require.NoError(t, err)
	require.Empty(t, listAll())
}

// disableS3KeepAlives makes the S3 buckets opened during the test close each
// connection after its request, so the package's goroutine leak check does not
// trip over keep-alive connections to a real S3 endpoint. The AWS SDK clones
// the transport it is configured with, so idle connections could not be
// closed afterwards.
func disableS3KeepAlives(t *testing.T) {
	blob.DefaultURLMux().SetOptions(&blob.URLOpenerOptions{
		ConfigureHTTPTransport: func(_ string, transport *http.Transport) {
			transport.DisableKeepAlives = true
		},
	})
	t.Cleanup(func() { blob.DefaultURLMux().SetOptions(nil) })
}
