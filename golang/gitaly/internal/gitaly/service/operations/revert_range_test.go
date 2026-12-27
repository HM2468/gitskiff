package operations

import (
	"context"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/featureflag"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
)

func TestUserRevert_range(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserRevertRange)
}

func testUserRevertRange(t *testing.T, ctx context.Context) {
	t.Parallel()

	ctx, cfg, repoProto, repoPath, client := setupOperationsService(t, ctx)
	repo := localrepo.NewTestRepo(t, cfg, repoProto)

	entry := func(path, content string) gittest.TreeEntry {
		return gittest.TreeEntry{Mode: "100644", Path: path, Content: content}
	}
	base := gittest.WriteCommit(t, cfg, repoPath, gittest.WithTreeEntries(entry("a", "1\n")))
	first := gittest.WriteCommit(t, cfg, repoPath, gittest.WithParents(base),
		gittest.WithTreeEntries(entry("a", "2\n")))
	tip := gittest.WriteCommit(t, cfg, repoPath, gittest.WithParents(first),
		gittest.WithTreeEntries(entry("a", "2\n"), entry("b", "new\n")))
	unrelated := gittest.WriteCommit(t, cfg, repoPath, gittest.WithTreeEntries(entry("c", "x\n")))

	request := func(branch, baseID string) *gitalypb.UserRevertRequest {
		gittest.Exec(t, cfg, "-C", repoPath, "branch", branch, tip.String())
		commit, err := repo.ReadCommit(ctx, git.Revision(tip))
		require.NoError(t, err)

		return &gitalypb.UserRevertRequest{
			Repository:   repoProto,
			User:         gittest.TestUser,
			Commit:       commit,
			BranchName:   []byte(branch),
			Message:      []byte("revert the range"),
			BaseCommitId: baseID,
		}
	}

	t.Run("reverts every commit of the range in one commit", func(t *testing.T) {
		response, err := client.UserRevert(ctx, request("revert-range", base.String()))
		require.NoError(t, err)

		reverted, err := repo.ReadCommit(ctx, git.Revision(response.GetBranchUpdate().GetCommitId()))
		require.NoError(t, err)
		baseCommit, err := repo.ReadCommit(ctx, git.Revision(base))
		require.NoError(t, err)

		require.Equal(t, baseCommit.GetTreeId(), reverted.GetTreeId())
		require.Equal(t, []string{tip.String()}, reverted.GetParentIds())
	})

	for _, tc := range []struct {
		desc   string
		branch string
		base   string
	}{
		{desc: "base is not an ancestor", branch: "revert-unrelated", base: unrelated.String()},
		{desc: "base equals the commit", branch: "revert-empty", base: tip.String()},
		{desc: "base is not an object ID", branch: "revert-invalid", base: "main"},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			_, err := client.UserRevert(ctx, request(tc.branch, tc.base))
			testhelper.RequireGrpcCode(t, err, codes.InvalidArgument)
		})
	}
}

func TestUserRebaseConfirmable_expectedOldOID(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserRebaseConfirmableExpectedOldOID)
}

func testUserRebaseConfirmableExpectedOldOID(t *testing.T, ctx context.Context) {
	t.Parallel()

	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)
	repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

	entry := func(path string) gittest.TreeEntry {
		return gittest.TreeEntry{Mode: "100644", Path: path, Content: path}
	}
	base := gittest.WriteCommit(t, cfg, repoPath, gittest.WithTreeEntries(entry("a")))
	expected := gittest.WriteCommit(t, cfg, repoPath, gittest.WithParents(base),
		gittest.WithTreeEntries(entry("a"), entry("b")))
	moved := gittest.WriteCommit(t, cfg, repoPath, gittest.WithParents(expected),
		gittest.WithTreeEntries(entry("a"), entry("b"), entry("c")), gittest.WithBranch("target"))
	source := gittest.WriteCommit(t, cfg, repoPath, gittest.WithParents(base),
		gittest.WithTreeEntries(entry("a"), entry("d")), gittest.WithBranch("source"))

	stream, err := client.UserRebaseConfirmable(ctx)
	require.NoError(t, err)
	require.NoError(t, stream.Send(&gitalypb.UserRebaseConfirmableRequest{
		UserRebaseConfirmableRequestPayload: &gitalypb.UserRebaseConfirmableRequest_Header_{
			Header: &gitalypb.UserRebaseConfirmableRequest_Header{
				Repository:     repoProto,
				User:           gittest.TestUser,
				Branch:         []byte("target"),
				CommitId:       source.String(),
				ExpectedOldOid: expected.String(),
			},
		},
	}))

	_, err = stream.Recv()
	require.NoError(t, err)
	require.NoError(t, stream.Send(buildUserRebaseConfirmableApplyRequest(true)))

	_, err = stream.Recv()
	require.Error(t, err, "a branch that moved must not be updated")
	require.Equal(t, moved, gittest.ResolveRevision(t, cfg, repoPath, "target"))
}
