package housekeeping

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"

	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/stats"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
)

// WriteCommitGraph updates the commit-graph in the given repository. The commit-graph is updated
// incrementally, except in the case where it doesn't exist yet or in case it is detected that the
// commit-graph is missing bloom filters.
func WriteCommitGraph(ctx context.Context, repo *localrepo.Repo) error {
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

	if missingBloomFilters {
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
