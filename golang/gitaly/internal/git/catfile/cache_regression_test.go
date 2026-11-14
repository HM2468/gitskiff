package catfile

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/helper"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
	"google.golang.org/grpc/metadata"
)

func TestCacheReusesProcessAcrossSessions(t *testing.T) {
	cfg, repo, _ := testcfg.BuildWithRepo(t)
	cache := newCache(time.Hour, 10, helper.NewManualTicker())
	t.Cleanup(cache.Stop)
	cache.cachedProcessDone = sync.NewCond(&sync.Mutex{})
	executor := newRepoExecutor(t, cfg, repo)
	ctx, cancel := context.WithCancel(testhelper.Context(t))
	ctx = metadata.NewIncomingContext(ctx, metadata.Pairs(SessionIDField, "first"))
	reader, err := cache.ObjectInfoReader(ctx, executor)
	require.NoError(t, err)
	_, err = reader.Info(ctx, "HEAD")
	require.NoError(t, err)
	cache.cachedProcessDone.L.Lock()
	cancel()
	cache.cachedProcessDone.Wait()
	cache.cachedProcessDone.L.Unlock()

	secondCtx, secondCancel := context.WithCancel(testhelper.Context(t))
	secondCtx = metadata.NewIncomingContext(secondCtx, metadata.Pairs(SessionIDField, "second"))
	second, err := cache.ObjectInfoReader(secondCtx, executor)
	require.NoError(t, err)
	require.Same(t, reader, second)
	_, err = second.Info(secondCtx, "HEAD")
	require.NoError(t, err)
	require.Equal(t, float64(1), testutil.ToFloat64(cache.totalCatfileProcesses))
	cache.cachedProcessDone.L.Lock()
	secondCancel()
	cache.cachedProcessDone.Wait()
	cache.cachedProcessDone.L.Unlock()
}

func TestCacheReusesFourConcurrentReaders(t *testing.T) {
	t.Run("single slot baseline", func(t *testing.T) { testCacheConcurrentReaders(t, 1, 31) })
	t.Run("four slots", func(t *testing.T) { testCacheConcurrentReaders(t, 4, 4) })
}

func testCacheConcurrentReaders(t *testing.T, capacity int, expectedProcesses float64) {
	cfg, repo, _ := testcfg.BuildWithRepo(t)
	cache := newCache(time.Hour, 32, helper.NewManualTicker())
	cache.objectReaders.maxPerKey = capacity
	t.Cleanup(cache.Stop)
	cache.cachedProcessDone = sync.NewCond(&sync.Mutex{})
	executor := newRepoExecutor(t, cfg, repo)
	for wave := 0; wave < 10; wave++ {
		var cancels []context.CancelFunc
		for request := 0; request < 4; request++ {
			ctx, cancel := context.WithCancel(testhelper.Context(t))
			t.Cleanup(cancel)
			cancels = append(cancels, cancel)
			reader, err := cache.ObjectReader(ctx, executor)
			require.NoError(t, err)
			object, err := reader.Object(ctx, "HEAD")
			require.NoError(t, err)
			_, err = object.Read(make([]byte, 1))
			require.NoError(t, err)
			require.NoError(t, DrainSmallObject(ctx, object))
		}
		for _, cancel := range cancels {
			cache.cachedProcessDone.L.Lock()
			cancel()
			cache.cachedProcessDone.Wait()
			cache.cachedProcessDone.L.Unlock()
		}
		require.Equal(t, capacity, cache.objectReaders.EntryCount())
	}
	require.Equal(t, expectedProcesses, testutil.ToFloat64(cache.totalCatfileProcesses))
}

type blockingCacheable struct {
	started chan struct{}
	release chan struct{}
}

func (*blockingCacheable) isDirty() bool  { return false }
func (*blockingCacheable) isClosed() bool { return false }
func (b *blockingCacheable) close()       { close(b.started); <-b.release }

func TestCacheEvictionClosesOutsideLock(t *testing.T) {
	p := &processes{maxLen: 1}
	value := &blockingCacheable{started: make(chan struct{}), release: make(chan struct{})}
	p.Add(key{generation: "old"}, value, time.Now(), func() {})
	done := make(chan struct{})
	go func() { p.Evict(); close(done) }()
	<-value.started
	t.Cleanup(func() { close(value.release); <-done })
	checked := make(chan struct{})
	go func() { p.EntryCount(); close(checked) }()
	select {
	case <-checked:
	case <-time.After(time.Second):
		t.Fatal("closing a process held the cache lock")
	}
}
