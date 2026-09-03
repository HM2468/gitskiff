package repository

import (
	"context"

	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

const fullPathKey = "gitlab.fullpath"

// SetFullPath writes the provided path value into the repository's gitconfig under the
// "gitlab.fullpath" key.
func (s *server) SetFullPath(
	ctx context.Context,
	request *gitalypb.SetFullPathRequest,
) (*gitalypb.SetFullPathResponse, error) {
	if request.GetRepository() == nil {
		return nil, structerr.NewInvalidArgument("empty Repository")
	}

	if len(request.GetPath()) == 0 {
		return nil, structerr.NewInvalidArgument("no path provided")
	}

	repo := s.localrepo(request.GetRepository())

	if err := repo.SetConfig(ctx, fullPathKey, request.GetPath(), s.txManager); err != nil {
		return nil, structerr.NewInternal("setting config: %w", err)
	}

	return &gitalypb.SetFullPathResponse{}, nil
}
