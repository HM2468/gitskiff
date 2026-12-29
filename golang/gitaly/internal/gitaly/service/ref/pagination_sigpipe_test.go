package ref

import (
	"context"
	"errors"
	"fmt"
	"io"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/featureflag"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/updateref"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func TestFindLocalBranches_manyBranchesSmallPage(t *testing.T) {
	testhelper.NewFeatureSets(featureflag.ExactPaginationTokenMatch).Run(t, testFindLocalBranchesManyBranchesSmallPage)
}

func testFindLocalBranchesManyBranchesSmallPage(t *testing.T, ctx context.Context) {
	cfg, client := setupRefServiceWithoutRepo(t)
	repo, repoPath := gittest.CreateRepository(t, ctx, cfg)
	commitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("bulk-00000"))
	updater, err := updateref.New(ctx, localrepo.NewTestRepo(t, cfg, repo))
	require.NoError(t, err)
	defer testhelper.MustClose(t, updater)
	require.NoError(t, updater.Start())
	// Produce substantially more than a pipe buffer so pagination closes
	// stdout while for-each-ref is still writing.
	for i := 1; i < 4000; i++ {
		require.NoError(t, updater.Create(git.ReferenceName(fmt.Sprintf("refs/heads/bulk-%05d", i)), commitID))
	}
	require.NoError(t, updater.Commit())
	for _, token := range []string{"", "refs/heads/bulk-00010"} {
		t.Run(token, func(t *testing.T) {
			stream, err := client.FindLocalBranches(ctx, &gitalypb.FindLocalBranchesRequest{
				Repository:       repo,
				PaginationParams: &gitalypb.PaginationParameter{Limit: 2, PageToken: token},
			})
			require.NoError(t, err)
			var names []string
			for {
				response, err := stream.Recv()
				if errors.Is(err, io.EOF) {
					break
				}
				require.NoError(t, err)
				for _, branch := range response.GetBranches() {
					names = append(names, string(branch.GetName()))
				}
			}
			first := 0
			if token != "" {
				first = 11
			}
			require.Equal(t, []string{
				fmt.Sprintf("refs/heads/bulk-%05d", first),
				fmt.Sprintf("refs/heads/bulk-%05d", first+1),
			}, names)
		})
	}
}
