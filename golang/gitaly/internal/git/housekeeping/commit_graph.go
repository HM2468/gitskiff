package housekeeping

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"

	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/stats"
	"gitskiff.dev/gitaly/v15/internal/structerr"
)

// WriteCommitGraphConfig is the configuration used when writing a commit-graph.
type WriteCommitGraphConfig struct {
	// ReplaceChain causes the whole commit-graph chain to be replaced by a
	// single new commit-graph file instead of writing a new incremental one.
	// This is required after pruning objects: the existing chain may reference
	// commits that have just been pruned, which makes git-fsck(1) report the
	// commit-graph as inconsistent and makes Git fail to parse those commits.
	ReplaceChain bool
}

// WriteCommitGraph updates the commit-graph in the given repository. The commit-graph is updated
// incrementally, except in the case where it doesn't exist yet, in case it is detected that the
// commit-graph is missing bloom filters, or when ReplaceChain is set.
func WriteCommitGraph(ctx context.Context, repo *localrepo.Repo, cfg WriteCommitGraphConfig) error {
	repoPath, err := repo.Path()
	if err != nil {
		return err
	}

	missingBloomFilters := true
	if _, err := os.Stat(filepath.Join(repoPath, stats.CommitGraphRelPath)); err != nil {
		if !errors.Is(err, os.ErrNotExist) {
			return structerr.NewInternal("remove commit graph file: %w", err)
		}

		// objects/info/commit-graph file doesn't exists
		// check if commit-graph chain exists and includes Bloom filters
		if missingBloomFilters, err = stats.IsMissingBloomFilters(repoPath); err != nil {
			return structerr.NewInternal("should remove commit graph chain: %w", err)
		}
	}

	flags := []gitcmd.Option{
		gitcmd.Flag{Name: "--reachable"},
		gitcmd.Flag{Name: "--changed-paths"}, // enables Bloom filters
		gitcmd.ValueFlag{Name: "--size-multiple", Value: "4"},
	}

	if cfg.ReplaceChain || missingBloomFilters {
		// if commit graph doesn't use Bloom filters we instruct operation to replace
		// existent commit graph with the new one
		// https://git-scm.com/docs/git-commit-graph#Documentation/git-commit-graph.txt-emwriteem
		flags = append(flags, gitcmd.Flag{Name: "--split=replace"})
	} else {
		flags = append(flags, gitcmd.Flag{Name: "--split"})
	}

	var stderr bytes.Buffer
	if err := repo.ExecAndWait(ctx, gitcmd.Command{
		Name:   "commit-graph",
		Action: "write",
		Flags:  flags,
	}, gitcmd.WithStderr(&stderr)); err != nil {
		return structerr.NewInternal("writing commit-graph: %s: %v", err, stderr.String())
	}

	return nil
}
