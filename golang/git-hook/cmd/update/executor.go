package main

import (
	"fmt"
	"os"
	"strings"

	git "github.com/libgit2/git2go/v33"
	"pushguard/internal/auth"
	"pushguard/internal/debug"
	"pushguard/internal/hookcontext"
)

// DefaultMaxCheckedCommits is the fallback cap on how many new commits the
// push rules inspect in one ref update when the auth server does not supply
// one. A push exceeding the cap is rejected outright: silently skipping the
// excess would let unchecked commits through.
const DefaultMaxCheckedCommits = 100

type Executor struct {
	hc     *hookcontext.HookContext
	config *Config
}

func NewExecutor(hc *hookcontext.HookContext, c *Config) *Executor {
	return &Executor{hc: hc, config: c}
}

func (e *Executor) Exec(refName, oldrev, newrev string) error {
	// skip all check
	if !e.hc.PushChecks {
		debug.Fprintln(os.Stderr, "[EXEC] skip all checks because push checks are disabled: ", e.hc.PushChecks)
		return nil
	}

	ac := auth.NewAuthContext(e.config.App.AuthServer, AGENT, e.config.App.InternalToken, e.config.App.AuthTimeout)
	ur := auth.NewUpdateRequest(e.hc, ac)
	r, err := ur.Auth()
	if err != nil {
		return err
	}

	debug.Fprintln(os.Stderr, "[EXEC] get readonly dirs:", r.ReadonlyDirs)

	if err := e.filterEmailAndMessage(r, oldrev, newrev); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return err
	}

	// filter readonly dirs
	if err := e.filterReadonlyDirs(r, refName, oldrev, newrev); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return err
	}

	return nil
}

func (e *Executor) commitWalkBase(repo *git.Repository, oldrev string, newrevOid *git.Oid) (*git.Oid, error) {
	oldrevOid, err := git.NewOid(oldrev)
	if err != nil {
		return nil, err
	}

	if oldrev != hookcontext.ZERO_OID {
		return oldrevOid, nil
	}

	return e.headMergeBase(repo, oldrevOid, newrevOid)
}

func (e *Executor) headMergeBase(repo *git.Repository, oldrevOid, newrevOid *git.Oid) (*git.Oid, error) {
	h, err := repo.Head()
	if err != nil {
		return oldrevOid, nil
	}
	defer h.Free()

	head := h.Target()

	debug.Fprintf(os.Stderr, "[EXEC] headMergeBase head: %s, old: %s\n", h.Name(), head.String())

	baseOid, err := repo.MergeBase(newrevOid, head)
	if err != nil {
		return oldrevOid, nil
	}
	debug.Fprintf(os.Stderr, "[EXEC] headMergeBase merge-base %s: 00000000 -> %s\n", h.Name(), baseOid.String()[:8])

	return baseOid, nil
}

func (e *Executor) filterEmailAndMessage(ur *auth.UpdateResult, oldrev, newrev string) error {
	if !ur.NeedFilterEmailOrMessage() {
		debug.Fprintln(os.Stderr, "[EXEC] skip check email and message")
		return nil
	}

	if newrev == hookcontext.ZERO_OID {
		return nil
	}

	repo, err := git.OpenRepository(e.hc.Cwd)
	if err != nil {
		return err
	}
	defer repo.Free()

	newrevOid, err := git.NewOid(newrev)
	if err != nil {
		return fmt.Errorf("failed to parse the git object ID %q", newrev)
	}

	oldrevOid, err := e.commitWalkBase(repo, oldrev, newrevOid)
	if err != nil {
		return fmt.Errorf("failed to parse the git object ID %s", newrevOid)
	}

	debug.Fprintf(os.Stderr, "[EXEC] filterEmailAndMessage update check commit base: %s -> %s\n", oldrev, oldrevOid.String())

	w, err := repo.Walk()
	if err != nil {
		return err
	}
	defer w.Free()

	// filter commit from old to new
	w.Sorting(git.SortReverse)

	if !oldrevOid.IsZero() {
		if err := w.Hide(oldrevOid); err != nil {
			return err
		}
	}

	if err := w.Push(newrevOid); err != nil {
		return err
	}

	maxCommits := ur.MaxCheckedCommits
	if maxCommits <= 0 {
		maxCommits = DefaultMaxCheckedCommits
	}

	checked := 0
	for {
		var rev git.Oid
		if err := w.Next(&rev); err != nil {
			break
		}

		checked++
		if checked > maxCommits {
			return fmt.Errorf("Push rejected: this push contains more than %d new commits, which exceeds the push rules check limit. Split it into smaller pushes.", maxCommits)
		}

		c, err := repo.LookupCommit(&rev)
		if err != nil {
			return err
		}
		defer c.Free()

		debug.Fprintf(os.Stderr, "[EXEC] filterEmailAndMessage check commit: %s\n", c.Id().String())

		if err := ur.CheckCommitMessage(c); err != nil {
			return err
		}

		if err := ur.CheckEmail(c); err != nil {
			return err
		}

		if err := ur.CheckAuthorEmailSuffix(c); err != nil {
			return err
		}

		if err := ur.CheckRegisteredEmail(c); err != nil {
			return err
		}

		if err := ur.CheckCommitAuthor(c); err != nil {
			return err
		}
	}

	return nil
}

func (e *Executor) filterReadonlyDirs(ur *auth.UpdateResult, refName, oldrev, newrev string) error {
	if !ur.NeedFilterReadonlyDirs() {
		debug.Fprintln(os.Stderr, "[EXEC] skip check readonly dirs")
		return nil
	}

	// only check branch
	if !strings.HasPrefix(refName, hookcontext.BRANCH_PREFIX) {
		return nil
	}

	repo, err := git.OpenRepository(e.hc.Cwd)
	if err != nil {
		return err
	}
	defer repo.Free()

	oldrevOid, err := git.NewOid(oldrev)
	if err != nil {
		return fmt.Errorf("failed to parse the git object ID %q", oldrev)
	}

	newrevOid, err := git.NewOid(newrev)
	if err != nil {
		return fmt.Errorf("failed to parse the git object ID %q", newrev)
	}

	if oldrevOid.IsZero() {
		return ur.CheckReadonlyDirByOneCommit(repo, newrevOid)
	}

	if newrevOid.IsZero() {
		return ur.CheckReadonlyDirByOneCommit(repo, oldrevOid)
	}

	return ur.CheckReadonlyDirByDiff(repo, oldrevOid, newrevOid)
}
