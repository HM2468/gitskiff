package linguist

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestMissingCachedCommitForcesFullRecalculation(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, repoProto, repoPath := testcfg.BuildWithRepo(t)
	cache := catfile.NewCache(cfg)
	t.Cleanup(cache.Stop)
	repo := localrepo.NewTestRepo(t, cfg, repoProto)
	inst := New(cfg, testhelper.NewLogger(t), cache, repo)
	commit := git.ObjectID(strings.TrimSpace(string(gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", "HEAD"))))
	full, err := inst.needsFullRecalculation(ctx, git.ObjectID(strings.Repeat("1", len(commit))), commit)
	require.NoError(t, err)
	require.True(t, full)
}
