//go:build linux

package cgroups

import (
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config/cgroups"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
)

func TestNewManagerNoop(t *testing.T) {
	require.IsType(t, &NoopManager{}, NewManager(cgroups.Config{}, testhelper.SharedLogger(t), 1))
}
