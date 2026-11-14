package gitpipe

import (
	"context"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestCatfileCancellationWithCachedReaders(t *testing.T) {
	for _, kind := range []string{"object", "info"} {
		t.Run(kind, func(t *testing.T) {
			ctx, cancel := context.WithCancel(testhelper.Context(t))
			defer cancel()
			cfg, proto, path := testcfg.BuildWithRepo(t)
			cache := catfile.NewCache(cfg)
			t.Cleanup(cache.Stop)
			repo := localrepo.NewTestRepo(t, cfg, proto)
			blob := gittest.WriteBlob(t, cfg, path, []byte(strings.Repeat("x", 512*1024)))
			items := make([]RevisionResult, 1024)
			for i := range items {
				items[i].OID = blob
			}
			input := NewRevisionIterator(ctx, items)
			var iterator ObjectIterator
			if kind == "object" {
				reader, err := cache.ObjectReader(ctx, repo)
				require.NoError(t, err)
				iterator, err = CatfileObject(ctx, reader, input)
				require.NoError(t, err)
			} else {
				reader, err := cache.ObjectInfoReader(ctx, repo)
				require.NoError(t, err)
				iterator, err = CatfileInfo(ctx, reader, input)
				require.NoError(t, err)
			}
			require.True(t, iterator.Next())
			// Cancel with output unread and requests still buffered. Both producer
			// and consumer must release their queue references and terminate.
			cancel()
			require.False(t, iterator.Next())
			require.ErrorIs(t, iterator.Err(), context.Canceled)
		})
	}
}
