package command

import (
	"context"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"go.uber.org/goleak"
)

func TestWait_releasesCancellationWatcher(t *testing.T) {
	// Keep the context alive while checking for leaks: request cleanup would
	// otherwise hide a watcher that only exits when the request is cancelled.
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	baseline := goleak.IgnoreCurrent()
	for i := 0; i < 20; i++ {
		cmd, err := New(ctx, testhelper.SharedLogger(t), []string{"sh", "-c", "exit 0"})
		require.NoError(t, err)
		require.NoError(t, cmd.Wait())
	}
	require.NoError(t, goleak.Find(baseline))
}

func TestWait_concurrentCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	cmd, err := New(ctx, testhelper.SharedLogger(t), []string{"sh", "-c", "exec sleep 60"})
	require.NoError(t, err)
	var waiters sync.WaitGroup
	for i := 0; i < 8; i++ {
		waiters.Add(1)
		go func() {
			defer waiters.Done()
			require.Error(t, cmd.Wait())
		}()
	}
	cancel()
	waiters.Wait()
}
