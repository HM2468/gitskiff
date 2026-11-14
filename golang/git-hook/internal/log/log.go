package log

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	// #{TIME} #{HOOK_NAME} #{GL_ID} #{EXIT_CODE} #{PATH_WITH_NAMESPACE} #{PAYLOAD_TIME} #{SESSION} #{HOSTNAME}
	accessFormat = "(%s) [%s] %s %d %s %d %s %s\n"
	// #{TIME} #{HOOK_NAME} #{GL_ID} #{EXIT_CODE} (#{ERROR_MSG}) #{PATH_WITH_NAMESPACE} #{SESSION} #{HOSTNAME}
	errorFormat = "(%s) [%s] %s %d (%s) %s %s %s\n"
)

type Logger struct {
	hookName string
	_access  *os.File
	_error   *os.File
	fallback io.Writer // nil means os.Stderr
}

type Message struct {
	GLID        string
	ExitCode    int
	Pwn         string
	PayloadTime int64
	Session     string
	HostName    string
	ErrorMsg    string
}

func NewMessage() *Message {
	msg := &Message{}
	msg.HostName, _ = os.Hostname()
	return msg
}

// AppDir returns the installation directory of the hooks: the directory
// of the running executable, or its parent when it sits in a "bin" dir.
// Symlinks are resolved first so the <hook>.d/<hook> symlink layout used
// by gitaly's custom_hooks_dir still locates config/ and logs/ next to
// the real binaries (os.Executable does not resolve symlinks on darwin).
func AppDir() string {
	exe, err := os.Executable()
	if err != nil {
		return "."
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	exedir := filepath.Dir(exe)
	if filepath.Base(exedir) == "bin" {
		return filepath.Dir(exedir)
	}
	return exedir
}

// PathFilter expands the ${APPDIR} placeholder in config paths.
func PathFilter(key string) string {
	if key == "APPDIR" {
		return AppDir()
	}
	return ""
}

func (l *Logger) Init(accessPath, errorPath, hookName string) (err error) {
	l.hookName = hookName

	l._access, err = openLog(accessPath)
	if err != nil {
		return err
	}

	l._error, err = openLog(errorPath)
	if err != nil {
		_ = l._access.Close()
	}
	return err
}

func (l *Logger) write(file *os.File, msg string) {
	if n, err := file.WriteString(msg); err != nil || n != len(msg) {
		if err == nil {
			err = io.ErrShortWrite
		}
		fallback := l.fallback
		if fallback == nil {
			fallback = os.Stderr
		}
		_, _ = fmt.Fprintf(fallback, "hook log write failed: %v; record: %s", err, msg)
	}
}

func (l *Logger) accessf(format string, m ...any) {
	msg := fmt.Sprintf(format, filterMsgs(m)...)
	l.write(l._access, msg)
}

func (l *Logger) errorf(format string, m ...any) {
	msg := fmt.Sprintf(format, filterMsgs(m)...)
	l.write(l._error, msg)
}

func (l *Logger) AccessWithFormat(msg *Message) {
	t := time.Now().UTC().Format(time.RFC3339Nano)
	l.accessf(accessFormat, t, l.hookName, msg.GLID, msg.ExitCode, msg.Pwn, msg.PayloadTime, msg.Session, msg.HostName)
}

func (l *Logger) ErrorWithFormat(msg *Message) {
	t := time.Now().UTC().Format(time.RFC3339Nano)
	m := strings.ReplaceAll(msg.ErrorMsg, "\n", ". ")
	l.errorf(errorFormat, t, l.hookName, msg.GLID, msg.ExitCode, m, msg.Pwn, msg.Session, msg.HostName)
}

// filter message, replace "" to "-"
func filterMsg(msg any) any {
	v, ok := msg.(string)
	if !ok {
		return msg
	}

	if len(v) == 0 {
		return "-"
	}

	return msg
}

// filter messages, replace "" to "-"
func filterMsgs(msgs []any) []any {
	var tmp []any
	for _, arg := range msgs {
		tmp = append(tmp, filterMsg(arg))
	}
	return tmp
}

func openLog(path string) (*os.File, error) {
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY|os.O_CREATE, 0644)
	if err == nil {
		return f, nil
	}

	if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0775); err != nil {
		return nil, err
	}

	return os.OpenFile(path, os.O_APPEND|os.O_WRONLY|os.O_CREATE, 0644)
}
