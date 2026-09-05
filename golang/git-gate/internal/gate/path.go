package gate

import (
	"os"
	"path/filepath"
	"strings"
)

// MB is one megabyte in bytes.
const MB = int64(1024 * 1024)

// AppDir returns the directory of the running executable.
func AppDir() string {
	exe, err := os.Executable()
	if err != nil {
		return "."
	}
	return filepath.Dir(exe)
}

// PathNodeCanonicalize sanitizes a "owner/repo" path segment:
//   - trims leading/trailing slashes and spaces
//   - trims a trailing ".git" suffix
//   - returns "" if the result doesn't contain exactly one slash
func PathNodeCanonicalize(path string) string {
	path = strings.TrimSpace(path)
	path = strings.Trim(path, "/")
	path = strings.TrimSuffix(path, ".git")
	// must be exactly "owner/repo"
	parts := strings.SplitN(path, "/", 3)
	if len(parts) < 2 || parts[0] == "" || parts[1] == "" {
		return ""
	}
	// only keep owner/repo, discard any deeper path
	return parts[0] + "/" + parts[1]
}
