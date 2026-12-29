package repository

//nolint:depguard
import (
	"context"
	"errors"
	"fmt"
	"io/ioutil" //nolint:staticcheck // os.ReadDir returns DirEntry, not FileInfo
	"os"
	"path/filepath"

	gitalyerrors "gitskiff.dev/gitaly/v15/internal/errors"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/housekeeping"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/stats"
	"gitskiff.dev/gitaly/v15/internal/log"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/status"
)

func (s *server) GarbageCollect(ctx context.Context, in *gitalypb.GarbageCollectRequest) (*gitalypb.GarbageCollectResponse, error) {
	s.logger.WithFields(log.Fields{
		"WriteBitmaps": in.GetCreateBitmap(),
	}).DebugContext(ctx, "GarbageCollect")

	if in.GetRepository() == nil {
		return nil, structerr.NewInvalidArgument("%w", gitalyerrors.ErrEmptyRepository)
	}

	repo := s.localrepo(in.GetRepository())

	if err := housekeeping.CleanupWorktrees(ctx, repo); err != nil {
		return nil, err
	}

	if err := s.cleanupKeepArounds(ctx, repo); err != nil {
		return nil, err
	}

	// Perform housekeeping to cleanup stale lockfiles that may block GC
	if err := s.housekeepingManager.CleanStaleData(ctx, repo); err != nil {
		s.logger.WithError(err).WarnContext(ctx, "Pre gc housekeeping failed")
	}

	if err := s.gc(ctx, in); err != nil {
		return nil, err
	}

	// git gc may have pruned unreachable objects, so the commit-graph must be
	// rewritten from scratch: the existing chain may refer to commits that
	// don't exist anymore, which git-fsck(1) would report as inconsistent.
	if err := housekeeping.WriteCommitGraph(ctx, repo, housekeeping.WriteCommitGraphConfig{
		ReplaceChain: true,
	}); err != nil {
		return nil, err
	}

	stats.LogObjectsInfo(ctx, repo)

	return &gitalypb.GarbageCollectResponse{}, nil
}

func (s *server) gc(ctx context.Context, in *gitalypb.GarbageCollectRequest) error {
	config := append(housekeeping.GetRepackGitConfig(ctx, in.GetCreateBitmap()), gitcmd.ConfigPair{Key: "gc.writeCommitGraph", Value: "false"})

	var flags []gitcmd.Option
	if in.GetPruneExpire() != "" {
		flags = append(flags, gitcmd.Flag{Name: fmt.Sprintf("--prune=%s", in.GetPruneExpire())})
	}

	cmd, err := s.gitCmdFactory.New(ctx, in.GetRepository(),
		gitcmd.Command{Name: "gc", Flags: flags},
		gitcmd.WithConfig(config...),
	)
	if err != nil {
		if gitcmd.IsInvalidArgErr(err) {
			return structerr.NewInvalidArgument("GarbageCollect: gitCommand: %v", err)
		}

		if _, ok := status.FromError(err); ok {
			return err
		}
		return structerr.NewInternal("GarbageCollect: gitCommand: %v", err)
	}

	if err := cmd.Wait(); err != nil {
		return structerr.NewInternal("GarbageCollect: cmd wait: %v", err)
	}

	return nil
}

func (s *server) cleanupKeepArounds(ctx context.Context, repo *localrepo.Repo) error {
	repoPath, err := repo.Path()
	if err != nil {
		return nil
	}

	objectInfoReader, err := s.catfileCache.ObjectInfoReader(ctx, repo)
	if err != nil {
		return nil
	}

	keepAroundsPrefix := "refs/keep-around"
	keepAroundsPath := filepath.Join(repoPath, keepAroundsPrefix)

	refInfos, err := ioutil.ReadDir(keepAroundsPath)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}

	for _, info := range refInfos {
		if info.IsDir() {
			continue
		}

		refName := fmt.Sprintf("%s/%s", keepAroundsPrefix, info.Name())
		path := filepath.Join(repoPath, keepAroundsPrefix, info.Name())

		if err = checkRef(ctx, objectInfoReader, refName, info); err == nil {
			continue
		}

		if err := s.fixRef(ctx, repo, objectInfoReader, path, refName, info.Name()); err != nil {
			return err
		}
	}

	return nil
}

func checkRef(ctx context.Context, objectInfoReader catfile.ObjectInfoReader, refName string, info os.FileInfo) error {
	if info.Size() == 0 {
		return errors.New("checkRef: Ref file is empty")
	}

	_, err := objectInfoReader.Info(ctx, git.Revision(refName))
	return err
}

func (s *server) fixRef(ctx context.Context, repo *localrepo.Repo, objectInfoReader catfile.ObjectInfoReader, refPath string, name string, sha string) error {
	// So the ref is broken, let's get rid of it
	if err := os.RemoveAll(refPath); err != nil {
		return err
	}

	// If the sha is not in the the repository, we can't fix it
	if _, err := objectInfoReader.Info(ctx, git.Revision(sha)); err != nil {
		return nil
	}

	// The name is a valid sha, recreate the ref
	return repo.ExecAndWait(ctx, gitcmd.Command{
		Name: "update-ref",
		Args: []string{name, sha},
	}, gitcmd.WithRefTxHook(repo))
}
