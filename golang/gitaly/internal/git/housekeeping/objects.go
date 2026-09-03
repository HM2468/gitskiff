package housekeeping

import (
	"context"

	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/stats"
)

const (
	// looseObjectLimit is the limit of loose objects we accept both when doing incremental
	// repacks and when pruning objects.
	looseObjectLimit = 1024
)

// RepackObjectsConfig is configuration for RepackObjects.
type RepackObjectsConfig struct {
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
	if cfg.FullRepack {
		options = append(options,
			gitcmd.Flag{Name: "-A"},
			gitcmd.Flag{Name: "--pack-kept-objects"},
			gitcmd.Flag{Name: "-l"},
		)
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

	if err := WriteCommitGraph(ctx, repo); err != nil {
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
