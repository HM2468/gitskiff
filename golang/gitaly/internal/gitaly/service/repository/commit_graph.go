package repository

import (
	"context"

	gitalyerrors "gitskiff.dev/gitaly/v15/internal/errors"
	"gitskiff.dev/gitaly/v15/internal/git/housekeeping"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// WriteCommitGraph write or update commit-graph file in a repository
func (s *server) WriteCommitGraph(
	ctx context.Context,
	in *gitalypb.WriteCommitGraphRequest,
) (*gitalypb.WriteCommitGraphResponse, error) {
	if in.GetRepository() == nil {
		return nil, structerr.NewInvalidArgument("%w", gitalyerrors.ErrEmptyRepository)
	}

	repo := s.localrepo(in.GetRepository())

	if in.GetSplitStrategy() != gitalypb.WriteCommitGraphRequest_SizeMultiple {
		return nil, structerr.NewInvalidArgument("unsupported split strategy: %v", in.GetSplitStrategy())
	}

	if err := housekeeping.WriteCommitGraph(ctx, repo, housekeeping.WriteCommitGraphConfig{}); err != nil {
		return nil, err
	}

	return &gitalypb.WriteCommitGraphResponse{}, nil
}
