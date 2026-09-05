//go:build !linux

package cgroups

import (
	"gitskiff.dev/gitaly/v15/internal/gitaly/config/cgroups"
	"gitskiff.dev/gitaly/v15/internal/log"
)

func newCgroupManager(cgroups.Config, log.Logger, int) Manager {
	return &NoopManager{}
}

// No-op. The actual pruning operations are implemented in Cgroup V1/V2 managers.
func pruneOldCgroups(cgroups.Config, log.Logger) {}
