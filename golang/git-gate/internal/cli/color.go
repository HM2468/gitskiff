package cli

import "fmt"

const formatYellow = "\033[33m%s\033[0m"

// Yellow wraps msg in the yellow terminal color, used for version
// output.
func Yellow(msg string) string {
	return fmt.Sprintf(formatYellow, msg)
}
