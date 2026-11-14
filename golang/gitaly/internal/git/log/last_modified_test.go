package log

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

func TestMain(m *testing.M) { testhelper.Run(m) }

func TestParseLastModified(t *testing.T) {
	paths := map[string]bool{"dir": true, "file\n\tname": true}
	got, err := parseLastModified(strings.NewReader("^abc\tdir\x00def\tfile\n\tname\x00ghi\tignored\x00"), paths)
	require.NoError(t, err)
	require.Equal(t, map[string]string{"dir": "abc", "file\n\tname": "def"}, got)
	for _, input := range []string{"abc\tdir", "bad\x00", "\tdir\x00", "abc\tdir\x00def\tdir\x00"} {
		_, err := parseLastModified(strings.NewReader(input), paths)
		require.Error(t, err)
	}
}

func TestLastModifiedMatchesLog(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	repo := localrepo.NewTestRepo(t, cfg, proto)
	supported, err := SupportsLastModified(ctx, repo)
	require.NoError(t, err)
	version, err := repo.GitVersion(ctx)
	require.NoError(t, err)
	minimum, _ := git.ParseVersion("2.52.0")
	if version.LessThan(minimum) {
		require.False(t, supported)
	}
	if !supported {
		t.Skip("Git lacks last-modified; service tests exercise legacy path")
	}
	subtree := gittest.WriteTree(t, cfg, path, []gittest.TreeEntry{{Mode: "100644", Path: "file", Content: "nested"}})
	first := gittest.WriteCommit(t, cfg, path, gittest.WithBranch("main"), gittest.WithTreeEntries(
		gittest.TreeEntry{Mode: "100644", Path: "a", Content: "a"},
		gittest.TreeEntry{Mode: "040000", Path: "dir", OID: subtree},
		gittest.TreeEntry{Mode: "100644", Path: "newline\nfile", Content: "newline"},
	))
	gittest.WriteCommit(t, cfg, path, gittest.WithBranch("main"), gittest.WithParents(first), gittest.WithTreeEntries(
		gittest.TreeEntry{Mode: "100644", Path: "a", Content: "changed"},
		gittest.TreeEntry{Mode: "040000", Path: "dir", OID: subtree},
		gittest.TreeEntry{Mode: "100644", Path: "newline\nfile", Content: "newline"},
	))
	cache := catfile.NewCache(cfg)
	t.Cleanup(cache.Stop)
	reader, err := cache.ObjectReader(ctx, repo)
	require.NoError(t, err)
	paths := []string{"dir", "newline\nfile", "a"}
	got, err := LastCommitsForPaths(ctx, reader, repo, "main", paths, nil)
	require.NoError(t, err)
	for _, path := range paths {
		want, err := LastCommitForPath(ctx, reader, repo, "main", path, nil)
		require.NoError(t, err)
		require.Equal(t, want, got[path])
	}
	_, err = LastCommitsForPaths(ctx, reader, repo, "missing", paths, nil)
	require.Error(t, err)
}
