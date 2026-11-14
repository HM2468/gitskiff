package gitpipe

import (
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestRevlistMaxCountAndStdin(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	first := gittest.WriteCommit(t, cfg, path, gittest.WithMessage("first"))
	second := gittest.WriteCommit(t, cfg, path, gittest.WithMessage("second"), gittest.WithParents(first))
	repo := localrepo.NewTestRepo(t, cfg, proto)
	it := Revlist(ctx, repo, []string{second.String()}, WithMaxCount(1))
	var commits []git.ObjectID
	for it.Next() {
		commits = append(commits, it.ObjectID())
	}
	require.NoError(t, it.Err())
	require.Equal(t, []git.ObjectID{second}, commits)
	it = Revlist(ctx, repo, []string{second.String() + "\n--all"})
	require.False(t, it.Next())
	require.ErrorContains(t, it.Err(), "invalid revision")

	commit := gittest.WriteCommit(t, cfg, path, gittest.WithTreeEntries(
		gittest.TreeEntry{Path: "file with spaces", Mode: "100644", Content: "content"},
	))
	it = Revlist(ctx, repo, []string{commit.String() + ":file with spaces"}, WithObjects(), WithDisabledWalk())
	require.True(t, it.Next(), "path-scoped revisions must retain whitespace")
	require.False(t, it.Next())
	require.NoError(t, it.Err())
}
