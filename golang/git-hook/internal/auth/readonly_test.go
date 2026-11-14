package auth

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	git "github.com/libgit2/git2go/v33"
)

func TestReadonlyPathBoundaries(t *testing.T) {
	for _, rule := range []string{"docs", "docs/"} {
		response := &UpdateResult{ReadonlyDirs: []string{rule}}
		for _, path := range []string{"docs", "docs/a.txt", "docs/sub/b.txt"} {
			if response.readonlyDirsFullMatch(path) == nil {
				t.Fatalf("%q failed to protect %q", rule, path)
			}
		}
		for _, path := range []string{"", "docs-other/a.txt", "other/docs/a.txt"} {
			if err := response.readonlyDirsFullMatch(path); err != nil {
				t.Fatal(err)
			}
		}
	}
}

func TestReadonlyChecksChangedFilesAndDeletionTree(t *testing.T) {
	dir, err := os.MkdirTemp("", "hook-readonly-*")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	run := func(args ...string) string {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
		cmd.Env = append(os.Environ(), "GIT_CONFIG_GLOBAL="+os.DevNull, "GIT_CONFIG_NOSYSTEM=1", "GIT_AUTHOR_NAME=Test", "GIT_COMMITTER_NAME=Test", "GIT_AUTHOR_EMAIL=test@example.com", "GIT_COMMITTER_EMAIL=test@example.com")
		out, err := cmd.Output()
		if err != nil {
			t.Fatalf("git %v: %v", args, err)
		}
		return string(out)
	}
	run("init", "--quiet")
	write := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write("protected.txt", "original\n")
	write("public.txt", "original\n")
	run("add", ".")
	run("commit", "-qm", "initial")
	old, err := git.NewOid(run("rev-parse", "HEAD")[:40])
	if err != nil {
		t.Fatal(err)
	}
	write("public.txt", "changed\n")
	run("add", ".")
	run("commit", "-qm", "public edit")
	public, err := git.NewOid(run("rev-parse", "HEAD")[:40])
	if err != nil {
		t.Fatal(err)
	}
	run("mv", "protected.txt", "renamed.txt")
	run("commit", "-qm", "move protected file")
	renamed, err := git.NewOid(run("rev-parse", "HEAD")[:40])
	if err != nil {
		t.Fatal(err)
	}
	repo, err := git.OpenRepository(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer repo.Free()
	response := &UpdateResult{ReadonlyDirs: []string{"protected.txt"}}
	if err := response.CheckReadonlyDirByDiff(repo, old, public); err != nil {
		t.Fatal(err)
	}
	if err := response.CheckReadonlyDirByDiff(repo, public, renamed); err == nil {
		t.Fatal("protected removal/rename accepted")
	}
	if err := response.CheckReadonlyDirByOneCommit(repo, public); err == nil {
		t.Fatal("deletion of tree containing protected file accepted")
	}
	if err := response.CheckReadonlyDirByOneCommit(repo, renamed); err != nil {
		t.Fatal(err)
	}
}
