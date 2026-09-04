// Package hookbase provides the shared skeleton for git server hooks:
// command line flag handling, banner, locale bootstrap, yaml config
// loading and the run() wrapper with unified access/error logging.
package hookbase

import (
	"os"

	"pushguard/internal/debug"
)

// ExitCode is the process exit code of a hook.
type ExitCode int

// Hook exit codes.
const (
	ExitSuccess ExitCode = 0
	ExitError   ExitCode = 1
)

// Banner prints the hook start marker to stderr (debug builds only).
func Banner(hookName string) {
	debug.Fprintln(os.Stderr, debug.Blue("---> "+hookName+" start <---"))
}
