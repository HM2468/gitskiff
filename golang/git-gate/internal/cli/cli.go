// Package cli parses the command-line flags shared by the gitgate
// binaries: config path, daemon mode, signals, help and version.
package cli

import (
	"flag"
	"os"
)

// Arg holds the parsed command-line options.
type Arg struct {
	help              bool
	version           bool
	Daemon            bool
	StdLog            bool
	ConfigPath        string
	DefaultConfigPath string
	Signal            string
	VersionFunc       func()
	UsageFunc         func()
}

// Init registers the flags and parses os.Args. Help and version are
// handled by invoking the configured callbacks and exiting.
func (a *Arg) Init() {
	// help
	flag.BoolVar(&a.help, "h", false, "Usage message")
	flag.BoolVar(&a.help, "help", false, "Usage message")

	// version
	flag.BoolVar(&a.version, "v", false, "Version message")
	flag.BoolVar(&a.version, "version", false, "Version message")

	// daemon mode
	flag.BoolVar(&a.Daemon, "d", false, "Use daemon mode")
	flag.BoolVar(&a.Daemon, "D", false, "Use daemon mode")
	flag.BoolVar(&a.Daemon, "daemon", false, "Use daemon mode")

	flag.BoolVar(&a.StdLog, "stdlog", false, "Print Log to stdout (Invalid for daemon mode)")

	// config file path
	flag.StringVar(&a.ConfigPath, "c", a.DefaultConfigPath, "Config file path")
	flag.StringVar(&a.ConfigPath, "config", a.DefaultConfigPath, "Config file path")

	flag.StringVar(&a.Signal, "s", "", "Send signal to server")
	flag.StringVar(&a.Signal, "signal", "", "Send signal to server")

	flag.Usage = a.UsageFunc
	flag.Parse()

	a.invoke()
}

func (a *Arg) invoke() {
	if a.help {
		a.UsageFunc()
		os.Exit(0)
	}

	if a.version {
		a.VersionFunc()
		os.Exit(0)
	}

	if a.Daemon {
		a.StdLog = false
	}
}
