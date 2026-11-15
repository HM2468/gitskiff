package housekeeping

import (
	"context"
	"fmt"

	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/stats"
)

const (
	// looseObjectLimit is the limit of loose objects we accept both when doing incremental
	// repacks and when pruning objects.
	looseObjectLimit = 1024
)

// RepackObjectsConfig is configuration for RepackObjects.
type RepackObjectsConfig struct {
	// Geometric merges small packs with a factor of two instead of rewriting all packs.
	Geometric bool
	// Cruft retains unreachable objects in a cruft pack without expiring them.
	Cruft bool
	// WriteMultiPackIndex enables lookup and optional bitmaps across packs.
	WriteMultiPackIndex bool
	// FullRepack determines whether all reachable objects should be repacked into a single
	// packfile. This is much less efficient than doing incremental repacks, which only soak up
	// all loose objects into a new packfile.
	FullRepack bool
	// WriteBitmap determines whether reachability bitmaps should be written or not. There is no
	// reason to set this to `false`, except for legacy compatibility reasons with existing RPC
	// behaviour
	WriteBitmap bool
}

// RepackObjects repacks objects in the given repository and updates the commit-graph. The way
// objects are repacked is determined via the RepackObjectsConfig.
func RepackObjects(ctx context.Context, repo *localrepo.Repo, cfg RepackObjectsConfig) error {
	var options []gitcmd.Option
	if cfg.Geometric && (cfg.FullRepack || cfg.Cruft) || cfg.Cruft && !cfg.FullRepack || cfg.WriteBitmap && !cfg.FullRepack && !cfg.WriteMultiPackIndex {
		return fmt.Errorf("incompatible repack configuration")
	}
	if cfg.Geometric {
		options = append(options, gitcmd.ValueFlag{Name: "--geometric", Value: "2"}, gitcmd.Flag{Name: "-l"})
	} else if cfg.FullRepack {
		mode := "-A"
		if cfg.Cruft {
			mode = "--cruft"
		}
		options = append(options,
			gitcmd.Flag{Name: mode},
			gitcmd.Flag{Name: "--pack-kept-objects"},
			gitcmd.Flag{Name: "-l"},
		)
	}
	if cfg.WriteMultiPackIndex {
		options = append(options, gitcmd.Flag{Name: "--write-midx"})
	}

	if err := repo.ExecAndWait(ctx, gitcmd.Command{
		Name: "repack",
		Flags: append([]gitcmd.Option{
			gitcmd.Flag{Name: "-d"},
			// This can be removed as soon as we have upstreamed a
			// `repack.updateServerInfo` config option. See gitlab-org/git#105 for more
			// details.
			gitcmd.Flag{Name: "-n"},
		}, options...),
	}, gitcmd.WithConfig(GetRepackGitConfig(ctx, cfg.WriteBitmap)...)); err != nil {
		return err
	}

	if err := WriteCommitGraph(ctx, repo, WriteCommitGraphConfig{}); err != nil {
		return err
	}

	stats.LogObjectsInfo(ctx, repo)

	return nil
}

// GetRepackGitConfig returns configuration suitable for Git commands which write new packfiles.
func GetRepackGitConfig(ctx context.Context, bitmap bool) []gitcmd.ConfigPair {
	config := []gitcmd.ConfigPair{
		{Key: "pack.island", Value: "r(e)fs/heads"},
		{Key: "pack.island", Value: "r(e)fs/tags"},
		{Key: "pack.islandCore", Value: "e"},
		{Key: "repack.useDeltaIslands", Value: "true"},
	}

	if bitmap {
		config = append(config, gitcmd.ConfigPair{Key: "repack.writeBitmaps", Value: "true"})
		config = append(config, gitcmd.ConfigPair{Key: "pack.writeBitmapHashCache", Value: "true"})
	} else {
		config = append(config, gitcmd.ConfigPair{Key: "repack.writeBitmaps", Value: "false"})
	}

	return config
}
