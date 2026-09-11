package auth

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	git "github.com/libgit2/git2go/v33"
	"pushguard/internal/debug"
)

type PreReceiveResult struct {
	Result  int    `json:"result"`
	Message string `json:"message"`

	// MB
	SingleFileLimit      float32 `json:"file_limitsize"`
	UserSetFileSizeLimit float32 `json:"uflimit"`
}

func (prr *PreReceiveResult) filter(statusCode int) error {
	if statusCode > 199 && statusCode < 300 && prr.Result == 0 {
		return nil
	}

	if len(prr.Message) != 0 {
		return errors.New(prr.Message)
	}

	return fmt.Errorf("Auth server response: %d", statusCode)
}

type UpdateResult struct {
	Result  int    `json:"result"`
	Message string `json:"message"`

	// readonly dirs
	ReadonlyDirs []string `json:"dirs"`

	// about push config
	CommitMessageRegexStr string         `json:"cmrule"`
	CommitMessageRegex    *regexp.Regexp `json:"-"`
	OnlyAllowedSameEmail  bool           `json:"accheck"` // commitor and author

	// allowed author email suffixes; empty = rule disabled
	AuthorEmailSuffixes []string `json:"esuffixs"`

	// require author email to be one of RegisteredEmails (the pusher's
	// registered emails); RegisteredEmails is also used by the commit
	// ownership check (accheck)
	RegisteredCheck  bool     `json:"regcheck"`
	RegisteredEmails []string `json:"efilter"`

	// if not blank, author's name must match it
	ExpectAuthorName string `json:"expect_author_name"`

	// max new commits inspected per ref update; <=0 falls back to the default
	MaxCheckedCommits int `json:"maxcommits"`
}

func (ur *UpdateResult) filter(statusCode int) error {
	if ur.Result != 0 {
		return fmt.Errorf("Auth server response error: %s", ur.Message)
	}

	if ur.checkCommitMessageEnabled() {
		var regErr error
		ur.CommitMessageRegex, regErr = regexp.Compile(ur.CommitMessageRegexStr)
		if regErr != nil {
			msg := fmt.Sprintf("Build regexp %v", regErr)
			fmt.Fprintln(os.Stderr, msg)
			return errors.New(msg)
		}
	}

	return nil
}

func (ur *UpdateResult) checkCommitMessageEnabled() bool {
	return ur.CommitMessageRegexStr != ""
}

func (ur *UpdateResult) checkOnlyAllowedSameEmailEnabled() bool {
	return ur.OnlyAllowedSameEmail
}

func (ur *UpdateResult) checkExpectAuthorName() bool {
	return len(ur.ExpectAuthorName) != 0
}

func (ur *UpdateResult) checkEmailSuffixEnabled() bool {
	return len(ur.AuthorEmailSuffixes) > 0
}

func (ur *UpdateResult) isRegisteredEmail(email string) bool {
	for _, allowed := range ur.RegisteredEmails {
		if strings.EqualFold(email, allowed) {
			return true
		}
	}
	return false
}

func (ur *UpdateResult) NeedFilterReadonlyDirs() bool {
	return len(ur.ReadonlyDirs) > 0
}

func (ur *UpdateResult) NeedFilterEmailOrMessage() bool {
	if ur.checkCommitMessageEnabled() {
		return true
	}

	if ur.checkExpectAuthorName() {
		return true
	}

	if ur.checkEmailSuffixEnabled() {
		return true
	}

	if ur.RegisteredCheck {
		return true
	}

	return ur.checkOnlyAllowedSameEmailEnabled()
}

func (ur *UpdateResult) checkCommitMessageMatchRegex(commit *git.Commit) error {
	if !ur.checkCommitMessageEnabled() {
		return nil
	}

	message := strings.TrimSpace(commit.Message())
	if ur.CommitMessageRegex.MatchString(message) {
		return nil
	}

	errMsg := fmt.Sprintf("{%s} Commit message does not match the required pattern %q", commit.Id().String(), ur.CommitMessageRegexStr)
	return errors.New(errMsg)
}

func (ur *UpdateResult) CheckCommitMessage(commit *git.Commit) error {
	return ur.checkCommitMessageMatchRegex(commit)
}

func (ur *UpdateResult) CheckCommitAuthor(commit *git.Commit) error {
	if !ur.checkExpectAuthorName() {
		return nil
	}

	if ur.ExpectAuthorName == commit.Author().Name {
		return nil
	}

	return errors.New(fmt.Sprintf("[%s] Commit author name does not match the expected %q", commit.Id().String(), ur.ExpectAuthorName))
}

func (ur *UpdateResult) checkOnlyAllowedSameEmail(commit *git.Commit) error {
	if !ur.checkOnlyAllowedSameEmailEnabled() {
		return nil
	}

	if commit.Author().Email != commit.Committer().Email {
		errMsg := fmt.Sprintf("{%s} Email mismatch: the author email must be the same as the committer email", commit.Id().String())
		return errors.New(errMsg)
	}

	// the author email must belong to the pusher
	if len(ur.RegisteredEmails) > 0 && !ur.isRegisteredEmail(commit.Author().Email) {
		errMsg := fmt.Sprintf("{%s} Author email %q does not belong to the pusher", commit.Id().String(), commit.Author().Email)
		return errors.New(errMsg)
	}

	return nil
}

func (ur *UpdateResult) CheckEmail(commit *git.Commit) error {
	// author's email same with commitor
	return ur.checkOnlyAllowedSameEmail(commit)
}

func (ur *UpdateResult) CheckAuthorEmailSuffix(commit *git.Commit) error {
	if !ur.checkEmailSuffixEnabled() {
		return nil
	}

	email := commit.Author().Email
	for _, suffix := range ur.AuthorEmailSuffixes {
		if strings.HasSuffix(email, suffix) {
			return nil
		}
	}

	errMsg := fmt.Sprintf("{%s} Author email %q does not match the allowed suffixes %v", commit.Id().String(), email, ur.AuthorEmailSuffixes)
	return errors.New(errMsg)
}

func (ur *UpdateResult) CheckRegisteredEmail(commit *git.Commit) error {
	if !ur.RegisteredCheck {
		return nil
	}

	if ur.isRegisteredEmail(commit.Author().Email) {
		return nil
	}

	errMsg := fmt.Sprintf("{%s} Author email %q is not registered in the system", commit.Id().String(), commit.Author().Email)
	return errors.New(errMsg)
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
