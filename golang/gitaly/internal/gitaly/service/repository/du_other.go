//go:build !darwin && !dragonfly && !freebsd && !netbsd && !openbsd

package repository

// duExcludeArgs returns the arguments that make GNU du(1) skip the files whose
// name matches mask.
func duExcludeArgs(mask string) []string {
	return []string{"--exclude=" + mask}
}
