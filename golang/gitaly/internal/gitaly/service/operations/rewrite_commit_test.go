package operations

import (
	"bytes"
	"testing"

	"github.com/golang/protobuf/ptypes/timestamp"
	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

func TestSuccessfulUserRewriteCommitRequest(t *testing.T) {
	ctx := testhelper.Context(t)

	ctx, cfg, repoProto, _, client := setupOperationsService(t, ctx)

	repo := localrepo.NewTestRepo(t, cfg, repoProto)

	masterHeadCommit, err := repo.ReadCommit(ctx, "master")
	commitMessage := []byte("commit subject\n\n\ncommit message body\n\n\n")

	request := &gitalypb.UserRewriteCommitRequest{
		Repository: repoProto,
		User:       gittest.TestUser,
		CommitId:   masterHeadCommit.Id,
		RefName:    []byte("refs/heads/master"),
		Message:    commitMessage,
		Action:     gitalypb.UserRewriteCommitRequest_REINIT,
		Timestamp:  &timestamp.Timestamp{Seconds: 1629166631, Nanos: 0},
	}

	response, err := client.UserRewriteCommit(ctx, request)
	require.NoError(t, err)
	require.Empty(t, response.GetGitError())

	rewrittenCommit, err := repo.ReadCommit(ctx, "master")
	require.NoError(t, err)

	subject := commitMessage[:bytes.IndexByte(commitMessage, byte('\n'))]
	require.Equal(t, rewrittenCommit, &gitalypb.GitCommit{
		Subject:   subject,
		Body:      commitMessage,
		BodySize:  int64(len(commitMessage)),
		Id:        response.Newrev,
		ParentIds: nil,
		TreeId:    masterHeadCommit.TreeId,
		Author: &gitalypb.CommitAuthor{
			Name:  gittest.TestUser.Name,
			Email: gittest.TestUser.Email,
			// Nanoseconds get ignored because commit timestamps aren't that granular.
			Date:     &timestamp.Timestamp{Seconds: 1629166631},
			Timezone: []byte(gittest.TimezoneOffset),
		},
		Committer: &gitalypb.CommitAuthor{
			Name:  []byte("hm"),
			Email: []byte("noreply@gmail.com"),
			// Nanoseconds get ignored because commit timestamps aren't that granular.
			Date:     &timestamp.Timestamp{Seconds: 1629166631},
			Timezone: []byte(gittest.TimezoneOffset),
		},
	})
}
