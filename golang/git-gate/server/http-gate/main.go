package main

import (
	"fmt"
	"net/http"
	"os"

	"gitgate/internal/appctl"
	"gitgate/internal/cli"
	"gitgate/internal/gate"
	"gitgate/internal/logging"
)

// Globals. VERSION/BUILDTIME/BUILDCOMMIT/GOVERSION are injected at
// build time via -ldflags (see Makefile).
var (
	logger = &logging.Slot{}
	config = &Config{}
	arg    = &cli.Arg{
		DefaultConfigPath: gate.AppDir() + "/config/http-gate.yml",
		UsageFunc:         usage,
		VersionFunc:       version,
	}
	VERSION     = "Basic version (Need to use make to build the package)"
	AGENT       = gate.StrCat("http-gate ", VERSION)
	BUILDTIME   string
	BUILDCOMMIT string
	GOVERSION   string
)

// serve runs the HTTP server under appctl (PID file + graceful
// shutdown) and exits non-zero on serving errors.
func serve(srv *http.Server) {
	server := appctl.NewExServer("http-gate", config.Log.PID, srv)

	if err := server.ListenAndServeEx(); err != nil {
		logger.ErrorWithFormat(logging.LogMsg{
			AccessType: "HTTP",
			ErrorMsg:   fmt.Sprintf("http-gate server running error: %v", err),
		})
		os.Exit(1)
	}

	logger.Access("All session processing finished, old server exit! (pid: %d)", os.Getpid())
}

// initialization parses flags and config, then handles the daemon /
// stop / restart control actions before the server starts.
func initialization() {
	arg.Init()

	if err := config.Init(); err != nil {
		die(err.Error())
	}
	if err := initLogger(); err != nil {
		die(err.Error())
	}

	if arg.Daemon {
		if err := appctl.AppDaemonizedEx("http-gate", config.Log.PID, config.Log.Error); err != nil {
			die("http-gate run as daemon failed: " + err.Error())
		}
	}

	switch arg.Signal {
	case "stop":
		// rename the pid file so a restart races cleanly
		oldPIDFile := gate.StrCat(config.Log.PID, ".old")
		_ = os.Rename(config.Log.PID, oldPIDFile)
		if err := appctl.AppExit("http-gate", oldPIDFile, false); err != nil {
			die("Stop http-gate error: " + err.Error())
		}
		os.Exit(0)
	case "restart":
		if err := appctl.NewAppRestart("http-gate", config.Log.PID); err != nil {
			die("Restart http-gate error: " + err.Error())
		}
		fmt.Printf("http-gate is [\x1b[32mrestarting\x1b[0m].\n")
		os.Exit(0)
	}
}

// initLogger wires the shared logger to the configured log files.
// Must run after config.Init().
func initLogger() error {
	logger.AccessPath = config.Log.Access
	logger.ErrorPath = config.Log.Error
	logger.Format = config.Log.Format
	logger.MaxSize = config.Log.MaxSize
	logger.MaxAge = config.Log.MaxAge
	logger.StdLog = arg.StdLog
	return logger.Init()
}

// die prints a message to stderr and exits with status 1.
func die(msg string) {
	fmt.Fprintln(os.Stderr, msg)
	os.Exit(1)
}

func usage() {
	fmt.Fprintf(os.Stderr, `http-gate - fast git front proxy server
Usage: %s [option]
 -c | --config   config path: default: %s/config/http-gate.yml
 -d | --daemon   Start server on daemon mode
 -s | --signal   send a signal to http-gate: stop, restart
 -v | --version  Version message
 -h | --help     Usage message
 --stdlog        print log to stdout (Invalid for daemon mode)
`, os.Args[0], gate.AppDir())
}

func version() {
	fmt.Fprintf(os.Stderr, `version:      %s
build time:   %s
build commit: %s
go version:   %s
`, cli.Yellow(VERSION), cli.Yellow(BUILDTIME), cli.Yellow(BUILDCOMMIT), cli.Yellow(GOVERSION))
}

func main() {
	initialization()

	app, err := NewApp()
	if err != nil {
		fmt.Println("init app error:", err)
		os.Exit(1)
	}

	srv := &http.Server{
		Addr:         config.App.Address,
		Handler:      app.router,
		IdleTimeout:  config.App.IdleTimeout,
		ReadTimeout:  config.App.ReadTimeout,
		WriteTimeout: config.App.WriteTimeout,
	}

	serve(srv)
}
