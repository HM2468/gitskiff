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

	// filter readonly dirs
	if err := e.filterReadonlyDirs(r, refName, oldrev, newrev); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return err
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
