package command

import (
	"context"
	"errors"
	"io"
	"os"
	"os/exec"
	"syscall"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
)

func TestCommand_stdoutLifecycle(t *testing.T) {
	t.Run("early wait stops unread output", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		cmd, err := New(ctx, testhelper.SharedLogger(t), []string{"head", "-c", "1000000", "/dev/zero"}, WithSetupStdout())
		require.NoError(t, err)
		var exitErr *exec.ExitError
		require.True(t, errors.As(cmd.Wait(), &exitErr), "unread output must not be drained silently")
		require.Equal(t, syscall.SIGPIPE, exitErr.Sys().(syscall.WaitStatus).Signal())
	})
	t.Run("cancellation reports closed output", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		cmd, err := New(ctx, testhelper.SharedLogger(t), []string{"cat", "/dev/zero"}, WithSetupStdout())
		require.NoError(t, err)
		_, err = io.ReadFull(cmd, make([]byte, 1024))
		require.NoError(t, err)
		cancel()
		_, err = io.Copy(io.Discard, cmd)
		require.ErrorIs(t, err, os.ErrClosed, "cancelled output must not look like a complete response")
		require.Error(t, cmd.Wait())
	})
	t.Run("fully consumed output succeeds", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		cmd, err := New(ctx, testhelper.SharedLogger(t), []string{"head", "-c", "1000000", "/dev/zero"}, WithSetupStdout())
		require.NoError(t, err)
		output, err := io.ReadAll(cmd)
		require.NoError(t, err)
		require.Len(t, output, 1000000)
		require.NoError(t, cmd.Wait())
	})
}
