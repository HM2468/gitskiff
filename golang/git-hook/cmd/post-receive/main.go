package main

import (
	"fmt"
	"os"

	"pushguard/internal/debug"
	"pushguard/internal/hookbase"
	"pushguard/internal/hookcontext"
	"pushguard/internal/log"
)

var (
	VERSION     = "Basic version (Need to use make to build the package)"
	BUILDTIME   = "Basic BUILDTIME (Need to use make to build the package)"
	BUILDCOMMIT = "Basic BUILDCOMMIT (Need to use make to build the package)"
	GOVERSION   = "Basic GOVERSION (Need to use make to build the package)"
)

func main() {
	hookbase.Banner("post-receive")

	hookbase.ParseArgs(
		"post-receive hook, Started by the receive-pack process, not the command line",
		hookbase.BuildInfo{
			Version:     VERSION,
			BuildTime:   BUILDTIME,
			BuildCommit: BUILDCOMMIT,
			GoVersion:   GOVERSION,
		},
	)

	var err error
	defer func() {
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error: %s\n", err.Error())
			os.Exit(int(hookbase.ExitError))
		}
	}()

	debug.Fprintln(os.Stderr, "[INIT] init config and logger")
	config := NewConfig()
	if err = config.Init(); err != nil {
		fmt.Fprintln(os.Stderr, "Hook initialization failed, please report to admin")
		return
	}

	logger := &log.Logger{}
	if err = logger.Init(config.Log.Access, config.Log.Error, "post-receive"); err != nil {
		fmt.Fprintln(os.Stderr, "Hook initialization failed, please report to admin")
		return
	}

	os.Exit(int(run(config, logger)))
}

func run(config *ConfigVars, logger *log.Logger) hookbase.ExitCode {
	return hookbase.Run(logger, func(msg *log.Message) error {
		debug.Fprintln(os.Stderr, "[INIT] init hook context")
		c, err := hookcontext.BuildForPostReceive(config.App.BranchLimit)
		if err != nil {
			msg.ErrorMsg = fmt.Sprintf("Build hook context err: %s", err.Error())
			return err
		}

		msg.GLID = c.GLID
		msg.Pwn = c.PathWithNamespace
		msg.Session = c.AppSession

		debug.Fprintln(os.Stderr, "[EXEC] executor build and start")
		if err := NewExecutor(c, config).Exec(); err != nil {
			msg.ErrorMsg = fmt.Sprintf("Executor exec err: %s", err.Error())
			return err
		}

		return nil
	})
}
