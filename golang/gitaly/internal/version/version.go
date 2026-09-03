package version

import (
	"fmt"
)

var (
	version  string
	commitID string
)

// GetVersionString returns a standard version header
func GetVersionString(binary string) string {
	return fmt.Sprintf("%s, version %v-g%v", binary, version, commitID)
}

// GetVersion returns the semver compatible version number
func GetVersion() string {
	return version
}

// GetCommitID returns the time at which the build took place
func GetCommitID() string {
	return commitID
}
