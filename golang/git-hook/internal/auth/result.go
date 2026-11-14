package auth

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	git "github.com/libgit2/git2go/v33"
	"pushguard/internal/debug"
)

type PreReceiveResult struct {
	Result  *int   `json:"result"`
	Message string `json:"message"`
}

func (prr *PreReceiveResult) reset() { *prr = PreReceiveResult{} }

func (prr *PreReceiveResult) filter(statusCode int) error {
	if statusCode > 199 && statusCode < 300 && prr.Result != nil && *prr.Result == 0 {
		return nil
	}

	if len(prr.Message) != 0 {
		return errors.New(prr.Message)
	}

	return fmt.Errorf("Auth server response: %d", statusCode)
}

type UpdateResult struct {
	Result  *int   `json:"result"`
	Message string `json:"message"`

	// readonly dirs
	ReadonlyDirs []string `json:"dirs"`
}

func (ur *UpdateResult) reset() { *ur = UpdateResult{} }

func (ur *UpdateResult) filter(statusCode int) error {
	if statusCode < 200 || statusCode >= 300 || ur.Result == nil || *ur.Result != 0 {
		return fmt.Errorf("Auth server response error (%d): %s", statusCode, ur.Message)
	}
	return nil
}

func (ur *UpdateResult) NeedFilterReadonlyDirs() bool {
	return len(ur.ReadonlyDirs) > 0
}

func (ur *UpdateResult) CheckReadonlyDirByOneCommit(repo *git.Repository, oid *git.Oid) error {
	newCommit, err := repo.LookupCommit(oid)
	if err != nil {
		return errors.New("failed to look up a commit in the repository")
	}
	defer newCommit.Free()

	t, err := newCommit.Tree()
	if err != nil {
		return err
	}
	defer t.Free()

	return t.Walk(func(s string, te *git.TreeEntry) error {
		if te.Type != git.ObjectBlob {
			return nil
		}

		entryPath := filepath.Join(s, te.Name)
		return ur.readonlyDirsFullMatch(entryPath)
	})
}

func (ur *UpdateResult) CheckReadonlyDirByDiff(repo *git.Repository, oldOid, newOid *git.Oid) error {
	oldCommit, err := repo.LookupCommit(oldOid)
	if err != nil {
		return errors.New("failed to look up a commit in the repository")
	}
	defer oldCommit.Free()

	newCommit, err := repo.LookupCommit(newOid)
	if err != nil {
		return errors.New("failed to look up a commit in the repository")
	}
	defer newCommit.Free()

	oldTree, err := oldCommit.Tree()
	if err != nil {
		return err
	}
	defer oldTree.Free()

	newTree, err := newCommit.Tree()
	if err != nil {
		return err
	}
	defer newTree.Free()

	diffOptions, err := git.DefaultDiffOptions()
	if err != nil {
		return err
	}

	diff, err := repo.DiffTreeToTree(oldTree, newTree, &diffOptions)
	if err != nil {
		return err
	}
	defer diff.Free()

	return diff.ForEach(func(delta git.DiffDelta, progress float64) (git.DiffForEachHunkCallback, error) {
		switch delta.Status {
		case git.DeltaAdded: // add file
			fallthrough
		case git.DeltaModified: // modify file
			fallthrough
		case git.DeltaCopied: // copy new path
			if err := ur.readonlyDirsFullMatch(delta.NewFile.Path); err != nil {
				return nil, err
			}
		case git.DeltaDeleted: // delete
			if err := ur.readonlyDirsFullMatch(delta.OldFile.Path); err != nil {
				return nil, err
			}
		default: // rename or other
			if err := ur.readonlyDirsFullMatch(delta.NewFile.Path); err != nil {
				return nil, err
			}
			if err := ur.readonlyDirsFullMatch(delta.OldFile.Path); err != nil {
				return nil, err
			}
		}

		return func(dh git.DiffHunk) (git.DiffForEachLineCallback, error) {
			return func(line git.DiffLine) error {
				return nil
			}, nil
		}, nil

	}, git.DiffDetailLines)
}

func (ur *UpdateResult) readonlyDirsFullMatch(fullPath string) error {
	if fullPath == "" {
		return nil
	}

	debug.Fprintln(os.Stderr, "[EXEC] readonly_filter file_path:", fullPath)

	for _, v := range ur.ReadonlyDirs {
		if strings.HasSuffix(v, "/") && strings.HasPrefix(fullPath, v) {
			return fmt.Errorf("modifying the read-only path is not allowed: %s", fullPath)
		} else if v == fullPath {
			return fmt.Errorf("modifying the read-only path is not allowed: %s", fullPath)
		}
	}

	return nil
}
