package main

import (
	"os"

	"pushguard/internal/auth"
	"pushguard/internal/debug"
	"pushguard/internal/hookcontext"
)

const MB int64 = 1048576

type Executor struct {
	hc *hookcontext.HookContext
}

func NewExecutor(hc *hookcontext.HookContext) *Executor {
	return &Executor{hc: hc}
}

// When no quarantine object directory is set
//
//	It means that there is no new object and no need to collect
func (e *Executor) SkipCollect() bool {
	return len(e.hc.IncomingObjectDir) == 0
}

func (e *Executor) Exec() error {
	// Branch level auth and get value of repo limit
	ac := auth.NewAuthContext(config.App.AuthServer, AGENT, config.App.InternalToken, config.App.AuthTimeout)
	prr := auth.NewPreReceiveRequest(e.hc, ac)
	result, err := prr.Auth()
	if err != nil {
		printAuthError(err)
		return err
	}

	if e.SkipCollect() {
		return nil
	}

	debug.Fprintf(os.Stderr, "[EXEC] single file limit (quota): %.1fMB\n", result.SingleFileLimit)
	debug.Fprintf(os.Stderr, "[EXEC] single file limit (push config): %.1fMB\n", result.UserSetFileSizeLimit)

	collector := NewRepoCollector(
		e.hc.IncomingObjectDir,
		e.hc.Cwd,
		int64(result.SingleFileLimit)*MB,
		int64(result.UserSetFileSizeLimit)*MB,
	)

	err = collector.FilterLooseObject()
	if err != nil {
		return err
	}

	err = collector.FilterPackedObject()
	if err != nil {
		return err
	}

	collector.WarningMessage()
	return nil
}
