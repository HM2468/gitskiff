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
	hookbase.Banner("update")

	hookbase.ParseArgs(
		"update hook, Started by the receive-pack process, not the command line",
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
	config, logger, err := InitHook("update " + VERSION)
	if err != nil {
		fmt.Fprintln(os.Stderr, "Hook initialization failed, please report to admin")
		return
	}

	os.Exit(int(run(config, logger)))
}

func run(config *Config, logger *log.Logger) hookbase.ExitCode {
	return hookbase.Run(logger, func(msg *log.Message) error {
		debug.Fprintln(os.Stderr, "[INIT] init hook context")
		ctx, err := hookcontext.BuildForUpdate()
		if err != nil {
			msg.ErrorMsg = fmt.Sprintf("Build hook context err: %s", err.Error())
			return err
		}

		msg.GLID = ctx.GLID
		msg.Pwn = ctx.PathWithNamespace
		msg.Session = ctx.AppSession

		var refName, oldrev, newrev string
		// for update hook, only a ref in refMap
		for k, v := range ctx.RefMap {
			refName = k
			oldrev = v.Old
			newrev = v.New
		}

		debug.Fprintf(os.Stderr, "[EXEC] update ref: %s: %s -> %s\n", refName, oldrev, newrev)
		debug.Fprintln(os.Stderr, "[EXEC] executor build and start")

		if err := NewExecutor(ctx, config).Exec(refName, oldrev, newrev); err != nil {
			msg.ErrorMsg = fmt.Sprintf("Executor exec err: %s", err.Error())
			return err
		}

		return nil
	})
}
