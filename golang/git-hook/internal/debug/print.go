package debug

import (
	"fmt"
	"io"
)

var DEBUG_PREFIX = Yellow("DEBUG:")

const (
	formatYellow = "\033[33m%s\033[0m"
	formatBlue   = "\033[34m%s\033[0m"
)

// Yellow wraps msg with the yellow ANSI color.
func Yellow(msg string) string {
	return fmt.Sprintf(formatYellow, msg)
}

// Blue wraps msg with the blue ANSI color.
func Blue(msg string) string {
	return fmt.Sprintf(formatBlue, msg)
}

func Fprintf(w io.Writer, format string, a ...any) (int, error) {
	if !DEBUG {
		return 0, nil
	}
	return fmt.Fprintf(w, fmt.Sprintf("%s %s", DEBUG_PREFIX, format), a...)
}

func Fprintln(w io.Writer, a ...any) (int, error) {
	if !DEBUG {
		return 0, nil
	}

	var m []any
	m = append(m, DEBUG_PREFIX)
	m = append(m, a...)

	return fmt.Fprintln(w, m...)
}
