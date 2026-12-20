//go:build darwin || dragonfly || freebsd || netbsd || openbsd

package repository

// duExcludeArgs returns the arguments that make BSD du(1) skip the files whose
// name matches mask. BSD du knows -I only: with --exclude it exits with a
// usage error (macOS development hosts run it).
func duExcludeArgs(mask string) []string {
	return []string{"-I", mask}
}
