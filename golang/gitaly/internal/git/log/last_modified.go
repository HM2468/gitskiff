package log

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/command"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// SupportsLastModified checks both the version and the command: distribution
// builds with the same version need not ship the same builtins.
func SupportsLastModified(ctx context.Context, repo *localrepo.Repo) (bool, error) {
	version, err := repo.GitVersion(ctx)
	if err != nil {
		return false, err
	}
	minimum, _ := git.ParseVersion("2.52.0")
	if version.LessThan(minimum) {
		return false, nil
	}
	var stdout, stderr strings.Builder
	err = repo.ExecAndWait(ctx, gitcmd.Command{Name: "last-modified", Flags: []gitcmd.Option{gitcmd.Flag{Name: "-h"}}}, gitcmd.WithStdout(&stdout), gitcmd.WithStderr(&stderr))
	if ctx.Err() != nil {
		return false, ctx.Err()
	}
	if err != nil {
		status, ok := command.ExitStatus(err)
		if !ok || (status != 129 && status != 1) {
			return false, err
		}
	}
	output := stdout.String() + stderr.String()
	return strings.Contains(output, "usage: git last-modified") && strings.Contains(output, "--max-depth"), nil
}

// LastCommitsForPaths walks history once and maps results back to selected tree
// entries. Git emits time order, while callers must retain tree/pagination order.
func LastCommitsForPaths(ctx context.Context, reader catfile.ObjectReader, repo gitcmd.RepositoryExecutor, revision git.Revision, paths []string, options *gitalypb.GlobalOptions) (map[string]*gitalypb.GitCommit, error) {
	result := make(map[string]*gitalypb.GitCommit, len(paths))
	if len(paths) == 0 {
		return result, nil
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	cmd, err := repo.Exec(ctx, gitcmd.Command{
		Name:  "last-modified",
		Flags: []gitcmd.Option{gitcmd.Flag{Name: "-t"}, gitcmd.ValueFlag{Name: "--max-depth", Value: "0"}, gitcmd.Flag{Name: "-z"}},
		Args:  []string{revision.String()}, PostSepArgs: paths,
	}, append(gitcmd.ConvertGlobalOptions(options), gitcmd.WithSetupStdout())...)
	if err != nil {
		return nil, err
	}
	defer func() { _ = cmd.Wait() }()
	wanted := make(map[string]bool, len(paths))
	for _, path := range paths {
		wanted[path] = true
	}
	ids, err := parseLastModified(cmd, wanted)
	if err != nil {
		cancel()
		return nil, err
	}
	if err := cmd.Wait(); err != nil {
		return nil, fmt.Errorf("last-modified: %w", err)
	}
	for _, path := range paths {
		id, ok := ids[path]
		if !ok {
			return nil, fmt.Errorf("last-modified omitted path %q", path)
		}
		commit, err := catfile.GetCommit(ctx, reader, git.Revision(id))
		if err != nil {
			return nil, err
		}
		result[path] = commit
	}
	return result, nil
}

func parseLastModified(input io.Reader, wanted map[string]bool) (map[string]string, error) {
	reader := bufio.NewReader(input)
	result := make(map[string]string, len(wanted))
	for {
		record, err := reader.ReadString(0)
		if err == io.EOF && len(record) == 0 {
			return result, nil
		}
		if err != nil {
			return nil, fmt.Errorf("reading last-modified record: %w", err)
		}
		id, path, ok := strings.Cut(strings.TrimSuffix(record, "\x00"), "\t")
		id = strings.TrimPrefix(id, "^")
		if !ok || id == "" || path == "" {
			return nil, fmt.Errorf("malformed last-modified record")
		}
		if wanted[path] {
			if _, exists := result[path]; exists {
				return nil, fmt.Errorf("duplicate last-modified path %q", path)
			}
			result[path] = id
		}
	}
}
