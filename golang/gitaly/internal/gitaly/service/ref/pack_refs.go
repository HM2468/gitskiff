package ref

import (
	"context"

	gitalyerrors "gitskiff.dev/gitaly/v15/internal/errors"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func (s *server) PackRefs(ctx context.Context, in *gitalypb.PackRefsRequest) (*gitalypb.PackRefsResponse, error) {
	if err := validatePackRefsRequest(in); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	if err := s.packRefs(ctx, in.GetRepository()); err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.PackRefsResponse{}, nil
}

func validatePackRefsRequest(in *gitalypb.PackRefsRequest) error {
	if in.GetRepository() == nil {
		return gitalyerrors.ErrEmptyRepository
	}
	return nil
}

func (s *server) packRefs(ctx context.Context, repository storage.Repository) error {
	cmd, err := s.gitCmdFactory.New(ctx, repository, gitcmd.Command{
		Name:  "pack-refs",
		Flags: []gitcmd.Option{gitcmd.Flag{Name: "--all"}},
	})
	if err != nil {
		return err
	}

	return cmd.Wait()
}
