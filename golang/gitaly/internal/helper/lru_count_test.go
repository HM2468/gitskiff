package helper

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
)

func setUp(t *testing.T) *LruCounter {
	lruCounter := NewLruCounter(100, 10)
	t.Cleanup(lruCounter.Clear)

	return lruCounter
}

func setUpBenchmark(b *testing.B) *LruCounter {
	lruCounter := NewLruCounter(100, 10)
	b.Cleanup(lruCounter.Clear)

	return lruCounter
}

func TestInc(t *testing.T) {
	lruCounter := setUp(t)
	for i := 0; i < lruCounter.maxEntries+2; i++ {
		id := fmt.Sprintf("%064d", i)
		path := fmt.Sprintf("repos/%s/%s/%s.git", id[0:2], id[2:4], id)
		require.Equal(t, 1, lruCounter.Incr(path))
	}
	require.Equal(t, lruCounter.maxEntries, lruCounter.Len())

	for i := 0; i < 2; i++ {
		id := fmt.Sprintf("%064d", i)
		path := fmt.Sprintf("repos/%s/%s/%s.git", id[0:2], id[2:4], id)
		require.Equal(t, 1, lruCounter.Incr(path))
	}
	require.Equal(t, lruCounter.maxEntries, lruCounter.Len())
}

func TestMax(t *testing.T) {
	lruCounter := setUp(t)

	_, ok := lruCounter.Max()
	require.False(t, ok)
	require.Equal(t, 0, lruCounter.Len())

	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000000.git")
	_, ok = lruCounter.Max()
	require.False(t, ok)
	require.Equal(t, 1, lruCounter.Len())

	for i := 0; i <= lruCounter.threshold; i++ {
		lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000001.git")
	}
	require.Equal(t, 2, lruCounter.Len())
	max, ok := lruCounter.Max()
	require.True(t, ok)
	require.Equal(t, "repos/00/00/0000000000000000000000000000000000000001.git", max)
	require.Equal(t, 1, lruCounter.Len())

	max, ok = lruCounter.Max()
	require.False(t, ok)
	require.Equal(t, "", max)
	require.Equal(t, 1, lruCounter.Len())
}

func TestLen(t *testing.T) {
	lruCounter := setUp(t)
	require.Equal(t, 0, lruCounter.Len())

	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000000.git")
	require.Equal(t, 1, lruCounter.Len())
	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000000.git")
	require.Equal(t, 1, lruCounter.Len())
	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000001.git")
	require.Equal(t, 2, lruCounter.Len())
}

func TestClear(t *testing.T) {
	lruCounter := setUp(t)
	require.Equal(t, 0, lruCounter.Len())
	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000000.git")
	require.Equal(t, 1, lruCounter.Len())

	lruCounter.Clear()
	require.Equal(t, 0, lruCounter.Len())
	lruCounter.Incr("repos/00/00/0000000000000000000000000000000000000000.git")
	require.Equal(t, 1, lruCounter.Len())
}

func BenchmarkInc(b *testing.B) {
	lruCounter := setUpBenchmark(b)

	for i := 0; i < b.N; i++ {
		id := fmt.Sprintf("%064d", i)
		path := fmt.Sprintf("repos/%s/%s/%s.git", id[0:2], id[2:4], id)
		lruCounter.Incr(path)
	}
}

func BenchmarkInc_parallel(b *testing.B) {
	lruCounter := setUpBenchmark(b)

	b.RunParallel(func(pb *testing.PB) {
		for pb.Next() {
			for i := 0; i < 1000; i++ {
				id := fmt.Sprintf("%064d", b.N)
				path := fmt.Sprintf("repos/%s/%s/%s.git", id[0:2], id[2:4], id)
				lruCounter.Incr(path)
			}
		}
	})
}
