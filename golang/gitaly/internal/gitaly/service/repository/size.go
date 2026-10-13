package repository

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"strconv"

	"gitskiff.dev/gitaly/v15/internal/command"
	"gitskiff.dev/gitaly/v15/internal/featureflag"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// RepositorySize returns the size of the specified repository in kibibytes. By default, this
// calculation is performed using the disk usage command.
func (s *server) RepositorySize(ctx context.Context, in *gitalypb.RepositorySizeRequest) (*gitalypb.RepositorySizeResponse, error) {
	repository := in.GetRepository()
	if err := s.locator.ValidateRepository(repository); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}
	repo := s.localrepo(repository)
	var size int64
	var err error

	if featureflag.RevlistForRepoSize.IsEnabled(ctx) {
		size, err = repo.Size(ctx)
		if err != nil {
			return nil, err
		}
		// return the size in kb to remain consistent
		size = size / 1024
	} else {
		path, err := repo.Path()
		if err != nil {
			return nil, err
		}
		size = s.getPathSize(ctx, path)
	}

	return &gitalypb.RepositorySizeResponse{Size: size}, nil
}

func (s *server) GetObjectDirectorySize(ctx context.Context, in *gitalypb.GetObjectDirectorySizeRequest) (*gitalypb.GetObjectDirectorySizeResponse, error) {
	repository := in.GetRepository()
	if err := s.locator.ValidateRepository(repository); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}
	repo := s.localrepo(repository)

	path, err := repo.ObjectDirectoryPath()
	if err != nil {
		return nil, err
	}

	return &gitalypb.GetObjectDirectorySizeResponse{Size: s.getPathSize(ctx, path)}, nil
}

func (s *server) getPathSize(ctx context.Context, path string) int64 {
	// Skip git temp packs; sizes read during background work may be off
	cmd, err := command.New(ctx, s.logger,
		[]string{"du", "-sk", "--exclude=tmp_pack_*", path},
		command.WithSetupStdout(),
	)
	if err != nil {
		s.logger.WithError(err).WarnContext(ctx, "ignoring du command error")
		return 0
	}

	sizeLine, err := io.ReadAll(cmd)
	if err != nil {
		s.logger.WithError(err).WarnContext(ctx, "ignoring command read error")
		return 0
	}

	if err := cmd.Wait(); err != nil {
		s.logger.WithError(err).WarnContext(ctx, "ignoring du wait error")
		return 0
	}

	sizeParts := bytes.Split(sizeLine, []byte("\t"))
	if len(sizeParts) != 2 {
		s.logger.WarnContext(ctx, fmt.Sprintf("ignoring du malformed output: %q", sizeLine))
		return 0
	}

	size, err := strconv.ParseInt(string(sizeParts[0]), 10, 0)
	if err != nil {
		s.logger.WithError(err).WarnContext(ctx, "ignoring parsing size error")
		return 0
	}

	return size
}
