package log

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func BenchmarkLastCommitsForPaths(b *testing.B) {
	ctx := testhelper.Context(b)
	cfg := testcfg.Build(b)
	proto, path := gittest.CreateRepository(b, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	repo := localrepo.NewTestRepo(b, cfg, proto)
	supported, err := SupportsLastModified(ctx, repo)
	require.NoError(b, err)
	if !supported {
		b.Skip("requires git last-modified")
	}
	paths := make([]string, 100)
	entries := make([]gittest.TreeEntry, len(paths))
	initial := gittest.WriteBlob(b, cfg, path, []byte("initial"))
	modified := gittest.WriteBlob(b, cfg, path, []byte("modified"))
	for i := range entries {
		paths[i] = fmt.Sprintf("file-%03d", i)
		entries[i] = gittest.TreeEntry{Mode: "100644", Path: paths[i], OID: initial}
	}
	var parents []git.ObjectID
	for i := 0; i < 100; i++ {
		entries[i].OID = modified
		id := gittest.WriteCommit(b, cfg, path, gittest.WithBranch("main"), gittest.WithParents(parents...), gittest.WithTreeEntries(entries...))
		parents = []git.ObjectID{id}
	}
	cache := catfile.NewCache(cfg)
	b.Cleanup(cache.Stop)
	reader, err := cache.ObjectReader(ctx, repo)
	require.NoError(b, err)
	for _, fast := range []bool{false, true} {
		b.Run(fmt.Sprintf("last-modified=%v", fast), func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				if fast {
					// Include the service's capability probe in the measured cost.
					ok, err := SupportsLastModified(ctx, repo)
					require.NoError(b, err)
					require.True(b, ok)
					_, err = LastCommitsForPaths(ctx, reader, repo, "main", paths, nil)
					require.NoError(b, err)
				} else {
					for _, path := range paths {
						_, err := LastCommitForPath(ctx, reader, repo, "main", path, nil)
						require.NoError(b, err)
					}
				}
			}
		})
	}
}
