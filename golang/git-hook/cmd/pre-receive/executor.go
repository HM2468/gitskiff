package main

import (
	"pushguard/internal/auth"
	"pushguard/internal/hookcontext"
)

type Executor struct{ hc *hookcontext.HookContext }

func NewExecutor(hc *hookcontext.HookContext) *Executor { return &Executor{hc: hc} }

// Gitaly calls Rails /allowed with the full quarantine before this custom hook.
// File-size and commit rules are enforced there via Git object RPCs.
func (e *Executor) Exec() error {
	ac := auth.NewAuthContext(config.App.AuthServer, AGENT, config.App.InternalToken, config.App.AuthTimeout)
	_, err := auth.NewPreReceiveRequest(e.hc, ac).Auth()
	return err
}
