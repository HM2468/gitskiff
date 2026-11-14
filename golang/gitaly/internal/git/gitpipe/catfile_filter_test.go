package gitpipe

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestCatfileTypeFilter(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	repo := localrepo.NewTestRepo(t, cfg, proto)
	gittest.WriteCommit(t, cfg, path, gittest.WithBranch("main"), gittest.WithTreeEntries(gittest.TreeEntry{Mode: "100644", Path: "file", Content: "reachable"}))
	gittest.WriteTag(t, cfg, path, "tag", "main", gittest.WriteTagConfig{Message: "annotated"})
	collect := func(ctx context.Context, repo *localrepo.Repo, opts ...CatfileInfoOption) []CatfileInfoResult {
		t.Helper()
		it := CatfileInfoAllObjects(ctx, repo, opts...)
		var results []CatfileInfoResult
		for it.Next() {
			results = append(results, it.Result())
		}
		require.NoError(t, it.Err())
		return results
	}
	for _, mode := range []string{"loose", "pack-bitmap", "midx-bitmap"} {
		t.Run(mode, func(t *testing.T) {
			if mode == "pack-bitmap" {
				gittest.Exec(t, cfg, "-C", path, "repack", "-a", "-d", "-b")
			}
			if mode == "midx-bitmap" {
				gittest.Exec(t, cfg, "-C", path, "repack", "-a", "-d", "-b", "--write-midx")
			}
			// Include loose unreachable objects and commits absent from bitmap coverage.
			gittest.WriteBlob(t, cfg, path, []byte(mode))
			gittest.WriteCommit(t, cfg, path, gittest.WithParents(), gittest.WithMessage(mode))
			all := collect(ctx, repo)
			for _, objectType := range []ObjectType{ObjectTypeBlob, ObjectTypeCommit, ObjectTypeTree, ObjectTypeTag} {
				var want []CatfileInfoResult
				for _, object := range all {
					if object.ObjectType() == string(objectType) {
						want = append(want, object)
					}
				}
				require.ElementsMatch(t, want, collect(ctx, repo, WithCatfileObjectTypeFilter(objectType)))
			}
			fast, err := supportsCatfileTypeFilter(ctx, repo, ObjectTypeBlob)
			require.NoError(t, err)
			version, err := repo.GitVersion(ctx)
			require.NoError(t, err)
			old, _ := git.ParseVersion("2.49.0")
			modern, _ := git.ParseVersion("2.54.0")
			if mode == "loose" || version.LessThan(old) {
				require.False(t, fast)
			} else if version.GreaterOrEqual(modern) {
				require.True(t, fast)
			}
		})
	}
	// A distribution can report a recent version without implementing the option.
	dir := t.TempDir()
	require.NoError(t, os.Mkdir(filepath.Join(dir, "real"), 0o755))
	require.NoError(t, os.Symlink(gittest.NewCommand(t, cfg, "version").Path, filepath.Join(dir, "real", "git")))
	script := filepath.Join(dir, "git")
	require.NoError(t, os.WriteFile(script, []byte("#!/bin/sh\nfor arg do\n case \"$arg\" in\n version) echo 'git version 2.54.0'; exit 0;;\n --filter*) echo 'error: unknown option filter' >&2; exit 129;;\n esac\ndone\nexec \"${0%/*}/real/git\" \"$@\"\n"), 0o755))
	unsupported := localrepo.NewTestRepo(t, cfg, proto, gitcmd.WithGitBinaryPath(script))
	fast, err := supportsCatfileTypeFilter(ctx, unsupported, ObjectTypeBlob)
	require.NoError(t, err)
	require.False(t, fast)
	require.ElementsMatch(t, collect(ctx, repo, WithCatfileObjectTypeFilter(ObjectTypeBlob)), collect(ctx, unsupported, WithCatfileObjectTypeFilter(ObjectTypeBlob)))
	bad := CatfileInfoAllObjects(ctx, repo, WithCatfileObjectTypeFilter("invalid"))
	require.False(t, bad.Next())
	require.Error(t, bad.Err())
	canceled, cancel := context.WithCancel(ctx)
	cancel()
	it := CatfileInfoAllObjects(canceled, repo, WithCatfileObjectTypeFilter(ObjectTypeBlob))
	require.False(t, it.Next())
	require.ErrorIs(t, it.Err(), context.Canceled)
	// Local bitmaps do not establish coverage of alternate object stores.
	_, alternatePath := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	gittest.WriteCommit(t, cfg, alternatePath, gittest.WithMessage("alternate commit"), gittest.WithTreeEntries(gittest.TreeEntry{Mode: "100644", Path: "alternate", Content: "alternate"}))
	require.NoError(t, os.WriteFile(filepath.Join(path, "objects/info/alternates"), []byte(filepath.Join(alternatePath, "objects")+"\n"), 0o644))
	fast, err = supportsCatfileTypeFilter(ctx, repo, ObjectTypeBlob)
	require.NoError(t, err)
	require.False(t, fast)
	var want []CatfileInfoResult
	for _, object := range collect(ctx, repo) {
		if object.ObjectType() == "blob" {
			want = append(want, object)
		}
	}
	require.ElementsMatch(t, want, collect(ctx, repo, WithCatfileObjectTypeFilter(ObjectTypeBlob)))
}

func BenchmarkCatfileTypeEnumeration(b *testing.B) {
	ctx := testhelper.Context(b)
	cfg := testcfg.Build(b)
	proto, path := gittest.CloneRepo(b, cfg, cfg.Storages[0])
	repo := localrepo.NewTestRepo(b, cfg, proto)
	gittest.Exec(b, cfg, "-C", path, "repack", "-a", "-d", "-b")
	fast, err := supportsCatfileTypeFilter(ctx, repo, ObjectTypeCommit)
	require.NoError(b, err)
	if !fast {
		b.Skip("requires native cat-file object-type filtering")
	}
	for _, native := range []bool{false, true} {
		name := "go-filter"
		if native {
			name = "git-filter"
		}
		b.Run(name, func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				opts := []CatfileInfoOption{WithSkipCatfileInfoResult(func(info *catfile.ObjectInfo) bool { return info.Type != "commit" })}
				if native {
					opts = append(opts, WithCatfileObjectTypeFilter(ObjectTypeCommit))
				}
				it := CatfileInfoAllObjects(ctx, repo, opts...)
				commits := 0
				for it.Next() {
					if it.Result().ObjectType() == "commit" {
						commits++
					}
				}
				require.NoError(b, it.Err())
				require.Greater(b, commits, 350)
			}
		})
	}
}
