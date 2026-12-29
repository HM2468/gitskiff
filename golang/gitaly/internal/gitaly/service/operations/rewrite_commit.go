package operations

import (
	"bytes"
	"context"
	"errors"
	"fmt"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/helper/text"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

// UserRewriteCommit replaces the message of a commit and updates the ref to the rewritten commit.
func (s *Server) UserRewriteCommit(ctx context.Context, req *gitalypb.UserRewriteCommitRequest) (*gitalypb.UserRewriteCommitResponse, error) {
	if err := validateUserRewriteCommitRequest(req); err != nil {
		return nil, status.Errorf(codes.InvalidArgument, "UserRewriteCommit: %v", err)
	}

	newrev, err := s.userRewriteCommit(ctx, req)
	if err != nil {
		var gitErr gitError
		if errors.As(err, &gitErr) {
			if gitErr.ErrMsg != "" {
				// we log an actual error as it would be lost otherwise (it is not sent back to the client)
				s.logger.WithError(err).ErrorContext(ctx, "user rewrite commit")
				return &gitalypb.UserRewriteCommitResponse{GitError: gitErr.ErrMsg}, nil
			}
		}

		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.UserRewriteCommitResponse{Newrev: string(newrev)}, nil
}

func (s *Server) userRewriteCommit(ctx context.Context, req *gitalypb.UserRewriteCommitRequest) ([]byte, error) {
	commitDate, err := dateFromProto(req)
	if err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	repo := s.localrepo(req.GetRepository())

	commit, err := repo.ReadCommit(ctx, git.Revision(req.GetCommitId()))
	if err != nil {
		return nil, err
	}

	subCmd := gitcmd.Command{
		Name:  "commit-tree",
		Args:  []string{commit.GetTreeId()},
		Flags: []gitcmd.Option{gitcmd.ValueFlag{Name: "-m", Value: string(req.GetMessage())}},
	}
	if req.GetAction() == gitalypb.UserRewriteCommitRequest_DEFAULT {
		for _, parentID := range commit.GetParentIds() {
			subCmd.Flags = append(subCmd.Flags, gitcmd.ValueFlag{Name: "-p", Value: parentID})
		}
	}

	var stdout, stderr bytes.Buffer
	if err := repo.ExecAndWait(ctx, subCmd,
		gitcmd.WithEnv(
			"GIT_COMMITTER_NAME=hm",
			"GIT_COMMITTER_EMAIL=noreply@gmail.com",
			fmt.Sprintf("GIT_COMMITTER_DATE=%d %s", commitDate.Unix(), commitDate.Format("-0700")),
			"GIT_AUTHOR_NAME="+string(req.GetUser().GetName()),
			"GIT_AUTHOR_EMAIL="+string(req.GetUser().GetEmail()),
			fmt.Sprintf("GIT_AUTHOR_DATE=%d %s", commitDate.Unix(), commitDate.Format("-0700")),
		),
		gitcmd.WithStdout(&stdout),
		gitcmd.WithStderr(&stderr),
	); err != nil {
		return nil, gitError{ErrMsg: stderr.String(), Err: err}
	}

	commitID := text.ChompBytes(stdout.Bytes())
	referenceName := git.ReferenceName(string(req.GetRefName()))
	if err := repo.UpdateRef(ctx, referenceName, git.ObjectID(commitID), ""); err != nil {
		return nil, err
	}
	return []byte(commitID), nil
}

func validateUserRewriteCommitRequest(req *gitalypb.UserRewriteCommitRequest) error {
	if req.GetRepository() == nil {
		return fmt.Errorf("empty Repository")
	}

	if req.GetUser() == nil {
		return fmt.Errorf("empty User")
	}

	if req.GetCommitId() == "" {
		return fmt.Errorf("empty commit_id")
	}

	if len(req.GetRefName()) == 0 {
		return fmt.Errorf("empty ref_name")
	}

	if len(req.GetMessage()) == 0 {
		return fmt.Errorf("empty Message")
	}

	if req.GetTimestamp() == nil {
		return fmt.Errorf("empty timestamp")
	}

	return nil
}
