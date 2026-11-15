package repository

import (
	"context"
	"fmt"
	"os"

	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/gitaly/repoutil"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func (s *server) CreateFork(ctx context.Context, req *gitalypb.CreateForkRequest) (*gitalypb.CreateForkResponse, error) {
	targetRepository := req.Repository
	sourceRepository := req.SourceRepository

	if sourceRepository == nil {
		return nil, status.Errorf(codes.InvalidArgument, "CreateFork: empty SourceRepository")
	}
	if targetRepository == nil {
		return nil, status.Errorf(codes.InvalidArgument, "CreateFork: empty Repository")
	}

	if err := repoutil.Create(ctx, s.logger, s.locator, s.gitCmdFactory, s.catfileCache, s.txManager, targetRepository, func(repo *gitalypb.Repository) error {
		targetPath, err := s.locator.GetPath(repo)
		if err != nil {
			return err
		}

		// git-clone(1) doesn't allow for the target path to exist, so we have to
		// remove it first.
		if err := os.RemoveAll(targetPath); err != nil {
			return fmt.Errorf("removing target path: %w", err)
		}

		// Ideally we'd just fetch into the already-created repo, but that wouldn't
		// allow us to easily set up HEAD to point to the correct ref. We thus have
		// no easy choice but to use git-clone(1).
		cmd, err := s.gitCmdFactory.NewWithoutRepo(ctx, gitcmd.Command{
			Name: "clone",
			Flags: []gitcmd.Option{
				gitcmd.Flag{Name: "--bare"},
			},
			Args: []string{
				gitcmd.InternalGitalyURL,
				targetPath,
			},
		}, gitcmd.WithInternalFetchWithSidechannel(&gitalypb.SSHUploadPackWithSidechannelRequest{
			Repository: sourceRepository,
		}), gitcmd.WithConfig(gitcmd.ConfigPair{
			// Disable consistency checks for fetched objects when creating a
			// fork. We don't want to end up in a situation where it's
			// impossible to create forks of repositories we already have
			// anyway because we have e.g. retroactively tightened the
			// consistency checks.
			Key: "fetch.fsckObjects", Value: "false",
		}), gitcmd.WithDisabledHooks())
		if err != nil {
			return fmt.Errorf("spawning fetch: %w", err)
		}

		if err := cmd.Wait(); err != nil {
			return fmt.Errorf("fetching source repo: %w", err)
		}

		if err := s.removeOriginInRepo(ctx, repo); err != nil {
			return fmt.Errorf("removing origin remote: %w", err)
		}

		return nil
	}); err != nil {
		return nil, structerr.NewInternal("creating fork: %w", err)
	}

	return &gitalypb.CreateForkResponse{}, nil
}
