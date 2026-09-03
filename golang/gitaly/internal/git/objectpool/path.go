package objectpool

import (
	"path/filepath"
)

// GetRelativePath will create the relative path to the ObjectPool from the
// storage path.
func (o *ObjectPool) GetRelativePath() string {
	return o.Repo.GetRelativePath()
}

// GetStorageName exposes the shard name, to satisfy the repository.GitRepo
// interface
func (o *ObjectPool) GetStorageName() string {
	return o.Repo.GetStorageName()
}

// FullPath on disk, depending on the storage path, and the pools relative path
func (o *ObjectPool) FullPath() string {
	storagePath, _ := o.locator.GetStorageByName(o.GetStorageName())
	return filepath.Join(storagePath, o.GetRelativePath())
}
