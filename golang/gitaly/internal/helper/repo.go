package helper

import (
	"os"

	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
)

// RepoPathEqual compares if two repositories are in the same location
func RepoPathEqual(a, b storage.Repository) bool {
	return a.GetStorageName() == b.GetStorageName() &&
		a.GetRelativePath() == b.GetRelativePath()
}

// RemoveEmptyDir remove empty directory
func RemoveEmptyDir(target string) bool {
	if info, err := os.Stat(target); os.IsNotExist(err) {
		return true
	} else if !info.IsDir() {
		return false
	}

	if err := os.Remove(target); err != nil {
		return false
	}
	return true
}
