package main

import (
	"fmt"
	"os"
	"path/filepath"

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
	AGENT       = "pre-receive " + VERSION
	CONFIG_PATH = filepath.Join(log.AppDir(), "config", "pre-receive.yml")

	config = NewConfig()
	logger = &log.Logger{}
)

func main() {
	hookbase.Banner("pre-receive")

	hookbase.ParseArgs(
		"pre-receive hook, Started by the receive-pack process, not the command line",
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
	if err = initHook(); err != nil {
		fmt.Fprintln(os.Stderr, "Hook initialization failed, please report to admin")
		return
	}

	os.Exit(int(run()))
}

func initHook() error {
	if err := config.Init(); err != nil {
		return err
	}

	return logger.Init(config.Log.Access, config.Log.Error, "pre-receive")
}

func run() hookbase.ExitCode {
	printWelcome()

	return hookbase.Run(logger, func(msg *log.Message) error {
		debug.Fprintln(os.Stderr, "[INIT] init hook context")
		c, err := hookcontext.BuildForPreReceive()
		if err != nil {
			msg.ErrorMsg = fmt.Sprintf("Build hook context err: %s", err.Error())
			return err
		}

		printTraceFlag(c.AppSession)

		msg.GLID = c.GLID
		msg.Pwn = c.PathWithNamespace
		msg.Session = c.AppSession

		debug.Fprintln(os.Stderr, "[INIT] executor build and start")
		if err := NewExecutor(c).Exec(); err != nil {
			msg.ErrorMsg = fmt.Sprintf("Executor exec err: %s", err.Error())
			return err
		}

		return nil
	})
}
