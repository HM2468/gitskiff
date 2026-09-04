package hookbase

import (
	"fmt"
	"os"
)

// BuildInfo carries the ldflags-injected build metadata of one hook binary.
type BuildInfo struct {
	Version     string
	BuildTime   string
	BuildCommit string
	GoVersion   string
}

// ParseArgs handles the -v/--version and -h/--help flags and exits the
// process on success. Hooks are started by receive-pack, not the command
// line, so any other arguments are ignored.
func ParseArgs(usage string, info BuildInfo) {
	if len(os.Args) != 2 {
		return
	}

	if os.Args[1] == "-v" || os.Args[1] == "--version" {
		printVersion(info)
		os.Exit(int(ExitSuccess))
	}

	if os.Args[1] == "-h" || os.Args[1] == "--help" {
		fmt.Println(usage)
		os.Exit(int(ExitSuccess))
	}
}

func printVersion(info BuildInfo) {
	fmt.Fprintf(os.Stderr, `version:      %s
build time:   %s
build commit: %s
go version:   %s
`, info.Version, info.BuildTime, info.BuildCommit, info.GoVersion)
}
