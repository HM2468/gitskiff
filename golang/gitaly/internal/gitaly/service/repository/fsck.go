package repository

import (
	"context"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func (s *server) Fsck(ctx context.Context, req *gitalypb.FsckRequest) (*gitalypb.FsckResponse, error) {
	// A single buffer keeps the relative order of messages that
	// git-fsck(1) alternates between stdout and stderr.
	var output strings.Builder

	repo := req.GetRepository()

	cmd, err := s.gitCmdFactory.New(ctx, repo,
		gitcmd.Command{Name: "fsck"},
		gitcmd.WithStdout(&output),
		gitcmd.WithStderr(&output),
	)
	if err != nil {
		return nil, err
	}

	if err = cmd.Wait(); err != nil {
		return &gitalypb.FsckResponse{Error: []byte(output.String())}, nil
	}

	return &gitalypb.FsckResponse{}, nil
}
