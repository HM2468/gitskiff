//go:build linux

package cgroups

import (
	"fmt"
	"io/fs"
	"math/rand"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"

	cgrps "github.com/containerd/cgroups/v3"
	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config/cgroups"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage/mode"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
)

func defaultCgroupsConfig() cgroups.Config {
	return cgroups.Config{
		HierarchyRoot: "gitaly",
		Repositories: cgroups.Repositories{
			Count:       3,
			MemoryBytes: 1024000,
			CPUShares:   256,
			CPUQuotaUs:  200,
		},
	}
}

func TestNewManager(t *testing.T) {
	cfg := cgroups.Config{Repositories: cgroups.Repositories{Count: 10}}

	manager := newCgroupManagerWithMode(cfg, testhelper.SharedLogger(t), 1, cgrps.Unified)
	require.IsType(t, &cgroupV2Handler{}, manager.handler)
	manager = newCgroupManagerWithMode(cfg, testhelper.SharedLogger(t), 1, cgrps.Legacy)
	require.Nil(t, manager)
	manager = newCgroupManagerWithMode(cfg, testhelper.SharedLogger(t), 1, cgrps.Hybrid)
	require.Nil(t, manager)
	manager = newCgroupManagerWithMode(cfg, testhelper.SharedLogger(t), 1, cgrps.Unavailable)
	require.Nil(t, manager)
}

type expectedCgroup struct {
	wantMemoryBytes int
	wantCPUShares   int
	wantCPUQuotaUs  int
	wantCFSPeriod   int
	wantCPUWeight   int
	wantCPUMax      string
}

func TestSetup_ParentCgroups(t *testing.T) {
	tests := []struct {
		name     string
		cfg      cgroups.Config
		expected expectedCgroup
	}{
		{
			name: "all config specified",
			cfg: cgroups.Config{
				MemoryBytes: 102400,
				CPUShares:   256,
				CPUQuotaUs:  200,
				Repositories: cgroups.Repositories{
					Count: 1,
				},
			},
			expected: expectedCgroup{
				wantMemoryBytes: 102400,
				wantCPUWeight:   256,
				wantCPUMax:      "200 100000",
			},
		},
		{
			name: "only memory limit set",
			cfg: cgroups.Config{
				MemoryBytes: 102400,
				Repositories: cgroups.Repositories{
					Count: 1,
				},
			},
			expected: expectedCgroup{
				wantMemoryBytes: 102400,
			},
		},
		{
			name: "only cpu shares set",
			cfg: cgroups.Config{
				CPUShares: 512,
				Repositories: cgroups.Repositories{
					Count: 1,
				},
			},
			expected: expectedCgroup{
				wantCPUWeight: 512,
			},
		},
		{
			name: "only cpu quota set",
			cfg: cgroups.Config{
				CPUQuotaUs: 200,
				Repositories: cgroups.Repositories{
					Count: 1,
				},
			},
			expected: expectedCgroup{
				wantCPUMax: "200 100000",
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()

			mock := newMock(t)

			pid := 1

			cfg := tt.cfg
			cfg.HierarchyRoot = "gitaly"
			cfg.Mountpoint = mock.rootPath()

			require.NoError(t, cfg.Validate())

			manager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)
			mock.setupMockCgroupFiles(t, manager, []uint{})

			require.False(t, manager.Ready())
			require.NoError(t, manager.Setup())
			require.True(t, manager.Ready())

			cgroupPath := filepath.Join("gitaly", fmt.Sprintf("gitaly-%d", pid))
			requireCgroupComponents(t, mock.rootPath(), cgroupPath, tt.expected)
		})
	}
}

func TestRepoCgroups(t *testing.T) {
	tests := []struct {
		name     string
		cfg      cgroups.Repositories
		expected expectedCgroup
	}{
		{
			name:     "all config specified",
			cfg:      defaultCgroupsConfig().Repositories,
			expected: expectedCgroup{
				wantMemoryBytes: 1024000,
				wantCPUWeight:   256,
				wantCPUMax:      "200 100000",
			},
		},
		{
			name: "only memory limit set",
			cfg: cgroups.Repositories{
				MemoryBytes: 1024000,
			},
			expected: expectedCgroup{
				wantMemoryBytes: 1024000,
			},
		},
		{
			name: "only cpu shares set",
			cfg: cgroups.Repositories{
				CPUShares: 512,
			},
			expected: expectedCgroup{
				wantCPUWeight: 512,
			},
		},
		{
			name: "only cpu quota set",
			cfg: cgroups.Repositories{
				CPUQuotaUs: 100,
			},
			expected: expectedCgroup{
				wantCPUMax: "100 100000",
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()

			mock := newMock(t)

			pid := 1
			cfg := defaultCgroupsConfig()
			cfg.Repositories = tt.cfg
			cfg.Repositories.Count = 3
			cfg.HierarchyRoot = "gitaly"
			cfg.Mountpoint = mock.rootPath()

			manager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)

			// Validate no shards have been created.
			requireShards(t, mock, manager, pid)

			// Create the base cgroups directory hierarchy.
			mock.setupMockCgroupFiles(t, manager, []uint{})

			require.False(t, manager.Ready())
			require.NoError(t, manager.Setup())
			require.True(t, manager.Ready())

			expectedShards := []uint{0} // Fixed - 0 is created by Setup()
			requireShards(t, mock, manager, pid, expectedShards...)

			for _, shard := range expectedShards {
				// The negative case where no directory should exist is asserted
				// by `requireShards()`.
				cgRelPath := filepath.Join(
					"gitaly", fmt.Sprintf("gitaly-%d", pid), fmt.Sprintf("repos-%d", shard),
				)

				requireCgroupComponents(t, mock.rootPath(), cgRelPath, tt.expected)
			}
		})
	}
}

func TestAddCommand(t *testing.T) {
	pid := rand.Intn(10)
	ctx := testhelper.Context(t)

	t.Run("without overridden key", func(t *testing.T) {
		mock, config := setupMockCgroup(t)
		require.NoError(t, config.Validate())

		manager := mock.newCgroupManager(config, testhelper.SharedLogger(t), pid)

		// Validate no shards have been created.
		requireShards(t, mock, manager, pid)

		// Create the base cgroups directory hierarchy.
		mock.setupMockCgroupFiles(t, manager, []uint{})

		require.NoError(t, manager.Setup())

		// Create a command and register it with the cgroups manager, which results in a new
		// shard being added.
		cmd := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
		require.NoError(t, cmd.Run())
		_, err := manager.AddCommand(cmd)
		require.NoError(t, err)

		expectedShards := []uint{0, 8} // Fixed - 0 is created by Setup(), 8 is created by the command
		requireShards(t, mock, manager, pid, expectedShards...)

		expectedShardsWithPIDs := []uint{8} // Fixed - only 8 was created due to running a command
		for _, shard := range expectedShardsWithPIDs {
			pidExistsInCgroupProcs(t, &mock, pid, cmd.Process.Pid, shard)
		}
	})

	t.Run("with overridden key", func(t *testing.T) {
		mock, config := setupMockCgroup(t)
		require.NoError(t, config.Validate())

		manager := mock.newCgroupManager(config, testhelper.SharedLogger(t), pid)

		// Validate no shards have been created.
		requireShards(t, mock, manager, pid)

		// Create the base cgroups directory hierarchy.
		mock.setupMockCgroupFiles(t, manager, []uint{})

		require.NoError(t, manager.Setup())

		// Create a command and register it with the cgroups manager, which results in a new
		// shard being added.
		cmd := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
		require.NoError(t, cmd.Run())
		_, err := manager.AddCommand(cmd, WithCgroupKey("foobar"))
		require.NoError(t, err)

		expectedShards := []uint{0, 9} // Fixed - 0 is created by Setup(), 9 is created by the command
		requireShards(t, mock, manager, pid, expectedShards...)

		expectedShardsWithPIDs := []uint{9} // Fixed - only 9 was created due to running a command
		for _, shard := range expectedShardsWithPIDs {
			pidExistsInCgroupProcs(t, &mock, pid, cmd.Process.Pid, shard)
		}
	})

	t.Run("when AllocationSet is set", func(t *testing.T) {
		mock, config := setupMockCgroup(t)
		config.Repositories.MaxCgroupsPerRepo = 3
		require.NoError(t, config.Validate())

		manager := mock.newCgroupManager(config, testhelper.SharedLogger(t), pid)
		mock.setupMockCgroupFiles(t, manager, []uint{0})
		require.NoError(t, manager.Setup())

		manager.rand = newMockRand(t, 3)

		expectedShards := []uint{8, 9, 0}

		// We add 3 commands to the manager, which means that shards 8, 9, and 0 will
		// contain PIDs.
		for i := 0; i < 3; i++ {
			cmd := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
			require.NoError(t, cmd.Run())
			_, err := manager.AddCommand(cmd)
			require.NoError(t, err)

			pidExistsInCgroupProcs(t, &mock, pid, cmd.Process.Pid, expectedShards[i])
		}

		requireShards(t, mock, manager, pid, expectedShards...)
	})
}

func TestMetrics(t *testing.T) {
	tests := []struct {
		name           string
		metricsEnabled bool
		pid            int
		expected       string
	}{
		{
			name:           "metrics enabled: true",
			metricsEnabled: true,
			pid:            1,
			expected: `# HELP gitaly_cgroup_cpu_cfs_periods_total Number of elapsed enforcement period intervals
# TYPE gitaly_cgroup_cpu_cfs_periods_total counter
gitaly_cgroup_cpu_cfs_periods_total{path="%s"} 10
# HELP gitaly_cgroup_cpu_cfs_throttled_periods_total Number of throttled period intervals
# TYPE gitaly_cgroup_cpu_cfs_throttled_periods_total counter
gitaly_cgroup_cpu_cfs_throttled_periods_total{path="%s"} 20
# HELP gitaly_cgroup_cpu_cfs_throttled_seconds_total Total time duration the Cgroup has been throttled
# TYPE gitaly_cgroup_cpu_cfs_throttled_seconds_total counter
gitaly_cgroup_cpu_cfs_throttled_seconds_total{path="%s"} 0.001
# HELP gitaly_cgroup_cpu_usage_total CPU Usage of Cgroup
# TYPE gitaly_cgroup_cpu_usage_total gauge
gitaly_cgroup_cpu_usage_total{path="%s",type="kernel"} 0
gitaly_cgroup_cpu_usage_total{path="%s",type="user"} 0
# HELP gitaly_cgroup_procs_total Total number of procs
# TYPE gitaly_cgroup_procs_total gauge
gitaly_cgroup_procs_total{path="%s",subsystem="cpu"} 1
gitaly_cgroup_procs_total{path="%s",subsystem="cpuset"} 1
gitaly_cgroup_procs_total{path="%s",subsystem="memory"} 1
`,
		},
		{
			name:           "metrics enabled: false",
			metricsEnabled: false,
			pid:            2,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()
			mock := newMock(t)

			config := defaultCgroupsConfig()
			config.Repositories.Count = 1
			config.Repositories.MemoryBytes = 1048576
			config.Repositories.CPUShares = 16
			config.Mountpoint = mock.rootPath()
			config.MetricsEnabled = tt.metricsEnabled

			manager1 := mock.newCgroupManager(config, testhelper.SharedLogger(t), tt.pid)

			mock.setupMockCgroupFiles(t, manager1, []uint{0})
			require.NoError(t, manager1.Setup())

			ctx := testhelper.Context(t)

			cmd := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
			require.NoError(t, cmd.Start())
			_, err := manager1.AddCommand(cmd)
			require.NoError(t, err)

			gitCmd1 := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
			require.NoError(t, gitCmd1.Start())
			_, err = manager1.AddCommand(gitCmd1)
			require.NoError(t, err)

			gitCmd2 := exec.CommandContext(ctx, cmdArgs[0], cmdArgs[1:]...)
			require.NoError(t, gitCmd2.Start())
			_, err = manager1.AddCommand(gitCmd2)
			require.NoError(t, err)
			defer func() {
				require.NoError(t, gitCmd2.Wait())
			}()

			require.NoError(t, cmd.Wait())
			require.NoError(t, gitCmd1.Wait())

			repoCgroupPath := filepath.Join(manager1.currentProcessCgroup(), "repos-0")

			testhelper.RequirePromMetrics(t, manager1, strings.ReplaceAll(tt.expected, "%s", repoCgroupPath))
		})
	}
}

func TestPruneOldCgroups(t *testing.T) {
	t.Parallel()

	testCases := []struct {
		desc           string
		cfg            cgroups.Config
		expectedPruned bool
		// setup returns a pid
		setup func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int
	}{
		{
			desc: "process belongs to another user",
			cfg: cgroups.Config{
				HierarchyRoot: "gitaly",
				Repositories: cgroups.Repositories{
					Count:       10,
					MemoryBytes: 10 * 1024 * 1024,
					CPUShares:   1024,
				},
			},
			setup: func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int {
				pid := 1
				cgroupManager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)
				mock.setupMockCgroupFiles(t, cgroupManager, []uint{0, 1, 2})
				require.NoError(t, cgroupManager.Setup())

				return pid
			},
			expectedPruned: true,
		},
		{
			desc: "no hierarchy root",
			cfg: cgroups.Config{
				HierarchyRoot: "",
				Repositories: cgroups.Repositories{
					Count:       10,
					MemoryBytes: 10 * 1024 * 1024,
					CPUShares:   1024,
				},
			},
			setup: func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int {
				pid := 1
				cgroupManager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)
				mock.setupMockCgroupFiles(t, cgroupManager, []uint{0, 1, 2})
				require.NoError(t, cgroupManager.Setup())
				return 1
			},
			expectedPruned: false,
		},
		{
			desc: "pid of finished process",
			cfg: cgroups.Config{
				HierarchyRoot: "gitaly",
				Repositories: cgroups.Repositories{
					Count:       10,
					MemoryBytes: 10 * 1024 * 1024,
					CPUShares:   1024,
				},
			},
			setup: func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int {
				cmd := exec.Command("ls")
				require.NoError(t, cmd.Run())
				pid := cmd.Process.Pid

				cgroupManager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)
				mock.setupMockCgroupFiles(t, cgroupManager, []uint{0, 1, 2})
				require.NoError(t, cgroupManager.Setup())

				memoryFile := filepath.Join(
					cfg.Mountpoint,
					cfg.HierarchyRoot,
					"memory.limit_in_bytes",
				)
				require.NoError(t, os.WriteFile(memoryFile, []byte{}, fs.ModeAppend))

				return pid
			},
			expectedPruned: true,
		},
		{
			desc: "pid of running process",
			cfg: cgroups.Config{
				HierarchyRoot: "gitaly",
				Repositories: cgroups.Repositories{
					Count:       10,
					MemoryBytes: 10 * 1024 * 1024,
					CPUShares:   1024,
				},
			},
			setup: func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int {
				pid := os.Getpid()

				cgroupManager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), pid)
				mock.setupMockCgroupFiles(t, cgroupManager, []uint{0, 1, 2})
				require.NoError(t, cgroupManager.Setup())

				return pid
			},
			expectedPruned: false,
		},
		{
			desc: "gitaly-0 directory is deleted",
			cfg: cgroups.Config{
				HierarchyRoot: "gitaly",
				Repositories: cgroups.Repositories{
					Count:       10,
					MemoryBytes: 10 * 1024 * 1024,
					CPUShares:   1024,
				},
			},
			setup: func(t *testing.T, cfg cgroups.Config, mock mockCgroup) int {
				cgroupManager := mock.newCgroupManager(cfg, testhelper.SharedLogger(t), 0)
				mock.setupMockCgroupFiles(t, cgroupManager, []uint{0, 1, 2})
				require.NoError(t, cgroupManager.Setup())

				return 0
			},
			expectedPruned: true,
		},
	}

	for _, tc := range testCases {
		t.Run(tc.desc, func(t *testing.T) {
			mock := newMock(t)
			tc.cfg.Mountpoint = mock.rootPath()

			root := filepath.Join(
				tc.cfg.Mountpoint,
				tc.cfg.HierarchyRoot,
			)
			require.NoError(t, os.MkdirAll(root, mode.Directory))

			pid := tc.setup(t, tc.cfg, mock)

			logger := testhelper.NewLogger(t)
			mock.pruneOldCgroups(tc.cfg, logger)

			// create cgroups directories with a different pid
			oldGitalyProcessDir := filepath.Join(
				root,
				fmt.Sprintf("gitaly-%d", pid),
			)

			if tc.expectedPruned {
				require.NoDirExists(t, oldGitalyProcessDir)
			} else {
				require.DirExists(t, oldGitalyProcessDir)
			}
		})
	}
}

func TestStats(t *testing.T) {
	t.Parallel()

	for _, tc := range []struct {
		desc          string
		mockFiles     []mockCgroupFile
		expectedStats Stats
	}{
		{
			desc: "empty statistics",
			mockFiles: []mockCgroupFile{
				{"memory.current", "0"},
				{"memory.max", "0"},
				{"cpu.stat", ""},
			},
			expectedStats: Stats{},
		},
		{
			desc: "cgroupfs recorded some stats",
			mockFiles: []mockCgroupFile{
				{"memory.max", "2000000000"},
				{"memory.current", "1234000000"},
				{"memory.events", `low 1
high 2
max 3
oom 4
oom_kill 5`},
				{"nr_throttled", "50"},
				{"throttled_usec", "1000000"},
				{"cpu.stat", `nr_periods 10
nr_throttled 50
throttled_usec 1000000`}, // 0.001 seconds
				{"memory.stat", `anon 234000000
file 235000000
inactive_anon 200000000
active_anon 34000000
inactive_file 100000000
active_file 135000000`},
			},
			expectedStats: Stats{
				ParentStats: CgroupStats{
					CPUThrottledCount:    50,
					CPUThrottledDuration: 0.001,
					MemoryUsage:          1234000000,
					MemoryLimit:          2000000000,
					OOMKills:             5,
					TotalAnon:            234000000,
					TotalActiveAnon:      34000000,
					TotalInactiveAnon:    200000000,
					TotalFile:            235000000,
					TotalActiveFile:      135000000,
					TotalInactiveFile:    100000000,
				},
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			mock := newMock(t)

			config := defaultCgroupsConfig()
			config.Repositories.Count = 1
			config.Repositories.MemoryBytes = 2000000000
			config.Repositories.CPUShares = 16
			config.Mountpoint = mock.rootPath()

			manager := mock.newCgroupManager(config, testhelper.SharedLogger(t), 1)

			mock.setupMockCgroupFiles(t, manager, []uint{0}, tc.mockFiles...)
			require.NoError(t, manager.Setup())

			stats, err := manager.Stats()
			require.NoError(t, err)
			require.Equal(t, tc.expectedStats, stats)
		})
	}
}

func requireCgroupComponents(t *testing.T, root string, cgroupPath string, expected expectedCgroup) {
	t.Helper()

	memoryMaxPath := filepath.Join(root, cgroupPath, "memory.max")
	requireCgroupWithInt(t, memoryMaxPath, expected.wantMemoryBytes)

	cpuWeightPath := filepath.Join(root, cgroupPath, "cpu.weight")
	requireCgroupWithInt(t, cpuWeightPath, calculateWantCPUWeight(expected.wantCPUWeight))

	cpuMaxPath := filepath.Join(root, cgroupPath, "cpu.max")
	requireCgroupWithString(t, cpuMaxPath, expected.wantCPUMax)
}

func readCgroupFile(t *testing.T, path string) []byte {
	t.Helper()

	// The cgroups package defaults to permission 0 as it expects the file to be existing (the kernel creates the file)
	// and its testing override the permission private variable to something sensible, hence we have to chmod ourselves
	// so we can read the file.
	require.NoError(t, os.Chmod(path, mode.File))

	return testhelper.MustReadFile(t, path)
}

func requireCgroupWithInt(t *testing.T, cgroupFile string, want int) {
	t.Helper()

	if want <= 0 {
		return
	}

	require.Equal(t,
		string(readCgroupFile(t, cgroupFile)),
		strconv.Itoa(want),
	)
}

func requireCgroupWithString(t *testing.T, cgroupFile string, want string) {
	t.Helper()

	if want == "" {
		return
	}
	require.Equal(t,
		string(readCgroupFile(t, cgroupFile)),
		want,
	)
}

func calculateWantCPUWeight(wantCPUWeight int) int {
	if wantCPUWeight == 0 {
		return 0
	}
	return 1 + ((wantCPUWeight-2)*9999)/262142
}

func requireShards(t *testing.T, mock mockCgroup, mgr *CGroupManager, pid int, expectedShards ...uint) {
	for shard := uint(0); shard < mgr.cfg.Repositories.Count; shard++ {
		shouldExist := slices.Contains(expectedShards, shard)

		cgroupPath := filepath.Join("gitaly",
			fmt.Sprintf("gitaly-%d", pid), fmt.Sprintf("repos-%d", shard))
		cgLock := mgr.status.getLock(cgroupPath)
		require.Equalf(t, shouldExist, cgLock.isCreated(),
			"shard %d should exist (%t) but got %t", shard, shouldExist, cgLock.isCreated())

		for _, diskPath := range mock.repoPaths(pid, shard) {
			if shouldExist {
				require.DirExists(t, diskPath)
			} else {
				require.NoDirExists(t, diskPath)
			}
		}
	}
}
