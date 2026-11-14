package main

import (
	"io"
	"os"
	"pushguard/internal/hookbase"
)

var (
	VERSION     = "Basic version (Need to use make to build the package)"
	BUILDTIME   = "Basic BUILDTIME (Need to use make to build the package)"
	BUILDCOMMIT = "Basic BUILDCOMMIT (Need to use make to build the package)"
	GOVERSION   = "Basic GOVERSION (Need to use make to build the package)"
)

// Retain the executable for already-installed custom-hook symlinks.
// Gitaly delivers the complete push to Rails /post_receive.
func main() {
	hookbase.ParseArgs("Compatibility hook; event delivery is owned by Gitaly and Rails", hookbase.BuildInfo{
		Version: VERSION, BuildTime: BUILDTIME, BuildCommit: BUILDCOMMIT, GoVersion: GOVERSION,
	})
	if _, err := io.Copy(io.Discard, os.Stdin); err != nil {
		os.Exit(1)
	}
}
