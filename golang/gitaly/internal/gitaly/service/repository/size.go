package repository

import (
	"bytes"
	"context"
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
		if size, err = s.getPathSize(ctx, path); err != nil {
			return nil, err
		}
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

	size, err := s.getPathSize(ctx, path)
	if err != nil {
		return nil, err
	}

	return &gitalypb.GetObjectDirectorySizeResponse{Size: size}, nil
}

// getPathSize returns the size of the file or directory at path in kibibytes,
// as counted by du(1). Git's temporary packfiles are skipped so that a size
// read while background work runs is not off. A du that fails is an error, not
// a size of zero: callers store the value, and zero would read as an empty
// repository.
func (s *server) getPathSize(ctx context.Context, path string) (int64, error) {
	cmd, err := command.New(ctx, s.logger, duSizeArgs(path), command.WithSetupStdout())
	if err != nil {
		return 0, structerr.NewInternal("%w", err)
	}

	sizeLine, err := io.ReadAll(cmd)
	if err != nil {
		return 0, structerr.NewInternal("%w", err)
	}

	if err := cmd.Wait(); err != nil {
		return 0, structerr.NewInternal("%w", err)
	}

	sizeParts := bytes.Split(sizeLine, []byte("\t"))
	if len(sizeParts) != 2 {
		return 0, structerr.NewInternal("du malformed output: %q", sizeLine)
	}

	size, err := strconv.ParseInt(string(sizeParts[0]), 10, 0)
	if err != nil {
		return 0, structerr.NewInternal("parsing du size: %w", err)
	}

	return size, nil
}

// duSizeArgs returns the command line that counts path in kibibytes with
// du(1), skipping the temporary packfiles.
func duSizeArgs(path string) []string {
	exclude := duExcludeArgs("tmp_pack_*")
	return append(append([]string{"du", "-sk"}, exclude...), path)
}
