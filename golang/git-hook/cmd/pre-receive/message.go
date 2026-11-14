package main

import (
	"fmt"
	"os"
)

func printWelcome() {
	fmt.Fprintf(os.Stderr, "Powered by \x1b[01;33m%s \x1b[0m[%s]\n", config.App.Logo, VERSION)
}

func printTraceFlag(session string) {
	fmt.Fprintf(os.Stderr, "Push trace ID: %s\n", session)
}
