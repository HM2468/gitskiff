package main

import (
	"errors"
	"fmt"
	"io/ioutil"
	"os"

	"gitgate/internal/appctl"
	"gitgate/internal/cli"
	"gitgate/internal/gate"
	"gitgate/internal/logging"
	"github.com/gliderlabs/ssh"
	gossh "golang.org/x/crypto/ssh"
)

// hostKeyMode is the file mode sshd requires for host keys.
const hostKeyMode os.FileMode = 0600

// Globals. VERSION/BUILDTIME/BUILDCOMMIT/GOVERSION are injected at
// build time via -ldflags (see Makefile).
var (
	logger = &logging.Slot{}
	config = &Config{}
	arg    = &cli.Arg{
		DefaultConfigPath: gate.AppDir() + "/config/ssh-gate.yml",
		UsageFunc:         usage,
		VersionFunc:       version,
	}
	VERSION     = "Basic version (Need to use make to build the package)"
	UA          = "ssh-gate:" + VERSION
	BUILDTIME   string
	BUILDCOMMIT string
	GOVERSION   string
)

// loadHostKeys parses and installs every configured host key. Keys
// with wrong permissions or parse errors are logged and skipped.
func loadHostKeys(server *ssh.Server) {
	for _, path := range config.HostKeys {
		st, err := os.Stat(path)
		if err != nil {
			continue
		}
		if perm := st.Mode().Perm(); perm != hostKeyMode {
			logger.ErrorWithFormat(logging.LogMsg{
				AccessType: "SSH",
				ErrorMsg:   fmt.Sprintf("This host_key_file '%s' permission is incorrect, expected '%s' , got '%s'", path, hostKeyMode.String(), perm.String()),
			})
		}

		pemBytes, err := ioutil.ReadFile(path)
		if err != nil {
			logger.ErrorWithFormat(logging.LogMsg{
				AccessType: "SSH",
				ErrorMsg:   fmt.Sprintf("AddHostKeyFile: %s", err),
			})
			continue
		}
		hostKey, err := gossh.ParsePrivateKey(pemBytes)
		if err != nil {
			logger.ErrorWithFormat(logging.LogMsg{
				AccessType: "SSH",
				ErrorMsg:   fmt.Sprintf("Fatal to parse host key: %s, %s", path, err),
			})
			continue
		}

		server.AddHostKey(hostKey)
	}
}

// serve runs the SSH server under appctl (PID file + graceful
// shutdown) and exits non-zero on serving errors.
func serve(srv *ssh.Server) {
	server := appctl.NewExServer("ssh-gate", config.Log.PID, srv)

	fmt.Println("ssh-gate will running on [" + srv.Addr + "]")

	err := server.ListenAndServeEx()
	if err != nil && !errors.Is(err, ssh.ErrServerClosed) {
		logger.ErrorWithFormat(logging.LogMsg{
			AccessType: "SSH",
			ErrorMsg:   fmt.Sprintf("ssh-gate server running error: %v", err),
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
		if err := appctl.AppDaemonizedEx("ssh-gate", config.Log.PID, config.Log.Error); err != nil {
			die("ssh-gate run as daemon failed: " + err.Error())
		}
	}

	switch arg.Signal {
	case "stop":
		// rename the pid file so a restart races cleanly
		oldPIDFile := gate.StrCat(config.Log.PID, ".old")
		os.Rename(config.Log.PID, oldPIDFile)
		if err := appctl.AppExit("ssh-gate", oldPIDFile, false); err != nil {
			die("Stop ssh-gate error: " + err.Error())
		}
		os.Exit(0)
	case "restart":
		if err := appctl.NewAppRestart("ssh-gate", config.Log.PID); err != nil {
			die("Restart ssh-gate error: " + err.Error())
		}
		fmt.Printf("ssh-gate is [\x1b[32mrestarting\x1b[0m].\n")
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
	fmt.Fprintf(os.Stderr, `ssh-gate - fast git front proxy server
Usage: %s [option]
 -c | --config   config path: default: %s/config/ssh-gate.yml
 -d | --daemon   Start server on daemon mode
 -s | --signal   send a signal to ssh-gate: stop, restart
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
	app := NewApp()
	server := &ssh.Server{
		Addr:             config.App.Address,
		Handler:          app.SessionHandler,
		PublicKeyHandler: app.PublicKeyHandler,
		MaxTimeout:       config.App.MaxTimeout,
		IdleTimeout:      config.App.IdleTimeout,
		Version:          "ssh-gate-" + VERSION,
	}
	loadHostKeys(server)

	serve(server)
}
