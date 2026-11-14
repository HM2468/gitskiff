package gitpipe

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/command"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/stats"
)

func supportsCatfileTypeFilter(ctx context.Context, repo *localrepo.Repo, objectType ObjectType) (bool, error) {
	if objectType == "" {
		return false, nil
	}
	switch objectType {
	case ObjectTypeBlob, ObjectTypeCommit, ObjectTypeTree, ObjectTypeTag:
	default:
		return false, fmt.Errorf("invalid cat-file object type %q", objectType)
	}
	version, err := repo.GitVersion(ctx)
	if err != nil {
		return false, err
	}
	minimum, _ := git.ParseVersion("2.49.0")
	if version.LessThan(minimum) {
		return false, nil
	}
	// Quarantine/overridden object directories may have different bitmap coverage.
	if repo.GetGitObjectDirectory() != "" || len(repo.GetGitAlternateObjectDirectories()) > 0 {
		return false, nil
	}
	path, err := repo.Path()
	if err != nil {
		return false, err
	}
	bitmap, err := stats.HasBitmap(path)
	if err != nil || !bitmap {
		return false, err
	}
	alternates, err := repo.InfoAlternatesPath()
	if err != nil {
		return false, err
	}
	if _, err := os.Stat(alternates); err == nil {
		return false, nil
	} else if !os.IsNotExist(err) {
		return false, err
	}
	// Probe the exact filter grammar with empty stdin, without enumerating objects.
	// Version numbers alone are insufficient for GitLab-patched/system Git builds.
	var stderr bytes.Buffer
	err = repo.ExecAndWait(ctx, gitcmd.Command{Name: "cat-file", Flags: []gitcmd.Option{
		gitcmd.Flag{Name: "--batch-check"},
		gitcmd.ValueFlag{Name: "--filter", Value: "object:type=" + string(objectType)},
	}}, gitcmd.WithStdin(strings.NewReader("")), gitcmd.WithStderr(&stderr))
	if ctx.Err() != nil {
		return false, ctx.Err()
	}
	if err == nil {
		return true, nil
	}
	if status, ok := command.ExitStatus(err); ok && (status == 129 || status == 128) {
		message := stderr.String()
		if strings.Contains(message, "unknown option") || strings.Contains(message, "takes no value") || strings.Contains(message, "invalid filter-spec") {
			return false, nil
		}
	}
	return false, fmt.Errorf("probing cat-file filter: %w, stderr: %q", err, stderr.String())
}
