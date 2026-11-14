package catfile

import (
	"context"
	"io"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestProcessesConcurrentPool(t *testing.T) {
	cfg, repo, _ := testcfg.BuildWithRepo(t)
	p := &processes{maxLen: 5, maxPerKey: 4}
	t.Cleanup(p.Evict)
	k := mustCreateKey(t, "pool", repo)
	var values []cacheable
	for i := 0; i < 5; i++ {
		value, cancel := mustCreateCacheable(t, cfg, repo)
		values = append(values, value)
		require.Equal(t, i == 4, p.Add(k, value, time.Now().Add(time.Hour), cancel))
	}
	require.Equal(t, 4, p.EntryCount())
	require.True(t, values[0].isClosed())
	// A burst can check out all four distinct processes, newest first.
	for i := 4; i > 0; i-- {
		entry, ok := p.Checkout(k)
		require.True(t, ok)
		require.Same(t, values[i], entry.value)
		entry.cancel()
		entry.value.close()
	}
	_, ok := p.Checkout(k)
	require.False(t, ok)
}

func TestDrainSmallObject(t *testing.T) {
	for _, tc := range []struct {
		name     string
		size     int64
		data     string
		canceled bool
		wantErr  error
		dirty    bool
	}{
		{name: "partial small", size: 8, data: "12345678"},
		{name: "threshold", size: MaxDrainSize, data: strings.Repeat("a", MaxDrainSize)},
		{name: "large", size: MaxDrainSize + 1, data: "a", dirty: true},
		{name: "canceled", size: 8, data: "12345678", canceled: true, dirty: true},
		{name: "truncated", size: 8, data: "abc", wantErr: io.ErrUnexpectedEOF, dirty: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			object := &Object{ObjectInfo: ObjectInfo{Size: tc.size}, bytesRemaining: tc.size, dataReader: io.LimitedReader{R: strings.NewReader(tc.data), N: tc.size}}
			_, err := object.Read(make([]byte, 1))
			require.NoError(t, err)
			if tc.canceled {
				cancel()
			}
			require.ErrorIs(t, DrainSmallObject(ctx, object), tc.wantErr)
			require.Equal(t, tc.dirty, object.isDirty())
		})
	}
}
