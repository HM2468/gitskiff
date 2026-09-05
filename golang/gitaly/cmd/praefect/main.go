package main

import (
	"log"
	"os"

	cli "gitskiff.dev/gitaly/v15/internal/cli/praefect"
)

func main() {
	if err := cli.NewApp().Run(os.Args); err != nil {
		log.Fatal(err)
	}
}
