// Package appctl provides graceful-shutdown server wrappers with
// PID-file management, daemonization and stop/restart helpers.
package appctl

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// Server is the interface satisfied by *http.Server and *ssh.Server
// (gliderlabs). Only the methods actually used by Serve are required.
type Server interface {
	// ListenAndServe starts listening. It should return only after the
	// server is stopped (analogue of http.Server.ListenAndServe).
	ListenAndServe() error
	// Shutdown gracefully stops the server. The context deadline is
	// respected.
	Shutdown(ctx context.Context) error
}

// ExServer wraps a Server and adds PID-file management plus graceful
// shutdown on SIGTERM/SIGINT/SIGUSR1.
type ExServer struct {
	name    string
	pidFile string
	srv     Server
}

// NewExServer creates an ExServer. name is used in log messages;
// pidFile is the path where the PID will be written; srv is the server
// to manage.
func NewExServer(name, pidFile string, srv Server) *ExServer {
	return &ExServer{name: name, pidFile: pidFile, srv: srv}
}

// ListenAndServeEx writes the PID file, starts the server and waits
// for SIGTERM, SIGINT or SIGUSR1 to initiate a graceful shutdown. It
// returns after all in-flight requests have completed.
func (e *ExServer) ListenAndServeEx() error {
	if err := writePID(e.pidFile); err != nil {
		return fmt.Errorf("%s: write PID file: %w", e.name, err)
	}
	defer removePID(e.pidFile)

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT, syscall.SIGUSR1)
	defer signal.Stop(sigCh)

	errCh := make(chan error, 1)
	go func() {
		errCh <- e.srv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		return err
	case <-sigCh:
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		return e.srv.Shutdown(ctx)
	}
}

// AppDaemonizedEx forks the process into the background by
// re-executing itself with the same arguments. The parent exits after
// the child is spawned. errLog is the path used for redirecting stderr
// in the child (may be empty).
func AppDaemonizedEx(name, pidFile, errLog string) error {
	// Already a daemon child?
	if os.Getenv("_PILOT_DAEMON") == "1" {
		return nil
	}

	args := os.Args

	// Build the child command via syscall.ForkExec.
	devNull, err := os.OpenFile(os.DevNull, os.O_RDWR, 0)
	if err != nil {
		return err
	}
	defer devNull.Close()

	var errFd uintptr = devNull.Fd()
	if len(errLog) > 0 {
		f, err := os.OpenFile(errLog, os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0640)
		if err == nil {
			defer f.Close()
			errFd = f.Fd()
		}
	}

	env := append(os.Environ(), "_PILOT_DAEMON=1")
	procAttr := &syscall.ProcAttr{
		Env:   env,
		Files: []uintptr{devNull.Fd(), devNull.Fd(), errFd},
		Sys:   &syscall.SysProcAttr{Setsid: true},
	}

	_, err = syscall.ForkExec(args[0], args, procAttr)
	if err != nil {
		return fmt.Errorf("%s: fork: %w", name, err)
	}
	os.Exit(0)
	return nil
}

// AppExit sends SIGTERM to the PID stored in pidFile, then waits for
// the process to exit. If force is true SIGKILL is sent instead.
func AppExit(name, pidFile string, force bool) error {
	pid, err := readPID(pidFile)
	if err != nil {
		return fmt.Errorf("%s: read PID: %w", name, err)
	}

	proc, err := os.FindProcess(pid)
	if err != nil {
		return fmt.Errorf("%s: find process %d: %w", name, pid, err)
	}

	sig := syscall.SIGTERM
	if force {
		sig = syscall.SIGKILL
	}

	if err := proc.Signal(sig); err != nil {
		return fmt.Errorf("%s: signal %d: %w", name, pid, err)
	}

	// Wait up to 30 s for process to exit.
	for i := 0; i < 60; i++ {
		time.Sleep(500 * time.Millisecond)
		if err := proc.Signal(syscall.Signal(0)); err != nil {
			// Process no longer exists.
			return nil
		}
	}
	return fmt.Errorf("%s: process %d did not exit in time", name, pid)
}

// NewAppRestart sends SIGUSR1 to the process identified by pidFile,
// asking it to shut down gracefully (a supervisor may then restart it).
func NewAppRestart(name, pidFile string) error {
	pid, err := readPID(pidFile)
	if err != nil {
		return fmt.Errorf("%s: read PID: %w", name, err)
	}
	proc, err := os.FindProcess(pid)
	if err != nil {
		return fmt.Errorf("%s: find process %d: %w", name, pid, err)
	}
	if err := proc.Signal(syscall.SIGUSR1); err != nil {
		return fmt.Errorf("%s: signal %d: %w", name, pid, err)
	}
	return nil
}

// ---------- helpers ----------

func writePID(path string) error {
	if path == "" {
		return nil
	}
	return os.WriteFile(path, []byte(strconv.Itoa(os.Getpid())+"\n"), 0644)
}

func removePID(path string) {
	if path != "" {
		_ = os.Remove(path)
	}
}

func readPID(path string) (int, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return 0, err
	}
	return strconv.Atoi(strings.TrimSpace(string(data)))
}
