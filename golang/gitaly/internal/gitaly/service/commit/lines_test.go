package commit

import (
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
)

func TestLines(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	request := &gitalypb.CommitLinesRequest{
		Repository: repo,
		Revision:   []byte("cb19058ecc02d01f8e4290b7e79cafd16a8839b6"),
		Limit:      1024 * 1024,
	}

	resp, err := client.CommitLines(ctx, request)
	require.NoError(t, err)
	require.Equal(t, int64(5517), resp.Lines)
}

func TestLinesEmptyRevision(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	request := &gitalypb.CommitLinesRequest{
		Repository: repo,
		Limit:      1024 * 1024,
	}
	resp, err := client.CommitLines(ctx, request)
	require.NoError(t, err)

	require.Equal(t, int64(4157), resp.Lines)
}

func TestInvalidCommitLinesRequestRevision(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	_, err := client.CommitLines(ctx, &gitalypb.CommitLinesRequest{
		Repository: repo,
		Revision:   []byte("--output=/meow"),
		Limit:      1024 * 1024,
	})
	testhelper.RequireGrpcCode(t, err, codes.InvalidArgument)
}

func TestAmbiguousRefCommitLinesRequestRevision(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	// gitlab-test repo has both a branch and a tag named 'v1.1.0'
	// b83d6e391c22777fca1ed3012fce84f633d7fed0 refs/heads/v1.1.0
	// 8a2a6eb295bb170b34c24c76c49ed0e9b2eaf34b refs/tags/v1.1.0
	_, err := client.CommitLines(ctx, &gitalypb.CommitLinesRequest{
		Repository: repo,
		Revision:   []byte("v1.1.0"),
	})
	require.NoError(t, err)
}
