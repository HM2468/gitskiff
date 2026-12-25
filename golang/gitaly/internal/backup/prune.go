package backup

import (
	"context"
	"errors"
	"fmt"
	"path"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
)

// ErrPruneRejected means that PruneBackups refused to delete anything because
// the chain it was asked to keep is not the latest, complete backup.
var ErrPruneRejected = errors.New("prune rejected")

// PruneStats counts what PruneBackups deleted.
type PruneStats struct {
	// Objects is the number of deleted blobs.
	Objects int64
	// Bytes is the total size of the deleted blobs.
	Bytes int64
}

// PruneBackups deletes the server-side backups of repo that are no longer
// needed. With keepBackupID it keeps the chain that starts with the full
// backup keepBackupID, which must be the latest backup, and deletes every other
// chain, the half-written directories of failed backups and the manifests
// that do not describe the kept chain. With deleteAll it deletes every backup
// of repo. It requires the pointer layout, whose LATEST files tell which chain
// is current, and is idempotent.
//
// Before deleting anything for keepBackupID it checks that the repository's
// LATEST points to keepBackupID, that the +latest manifest describes that
// chain only, and that every refs file of the chain and the bundle of its full
// backup exist. If any check fails it returns ErrPruneRejected and deletes
// nothing.
func PruneBackups(ctx context.Context, sink Sink, locator Locator, repo storage.Repository, keepBackupID string, deleteAll bool) (PruneStats, error) {
	if !usesPointerLayout(locator) {
		return PruneStats{}, fmt.Errorf("prune backups: %w: the backup layout must be %q", ErrPruneRejected, "pointer")
	}

	repoPath := strings.TrimSuffix(repo.GetRelativePath(), ".git")
	manifestDir := path.Join("manifests", repo.GetStorageName(), repo.GetRelativePath()) + "/"

	backups, err := sink.List(ctx, repoPath+"/")
	if err != nil {
		return PruneStats{}, fmt.Errorf("prune backups: %w", err)
	}
	manifests, err := sink.List(ctx, manifestDir)
	if err != nil {
		return PruneStats{}, fmt.Errorf("prune backups: %w", err)
	}

	if deleteAll {
		return deleteObjects(ctx, sink, append(backups, manifests...))
	}

	chainDir := path.Join(repoPath, keepBackupID) + "/"
	if err := checkKeptChain(ctx, sink, repo, repoPath, keepBackupID, chainDir, backups); err != nil {
		return PruneStats{}, fmt.Errorf("prune backups: %w", err)
	}

	var obsolete []SinkObject
	for _, obj := range backups {
		if obj.Path != path.Join(repoPath, "LATEST") && !strings.HasPrefix(obj.Path, chainDir) {
			obsolete = append(obsolete, obj)
		}
	}

	loader := NewManifestLoader(sink)
	for _, obj := range manifests {
		name := path.Base(obj.Path)
		if name == latestManifestName+".toml" {
			continue
		}
		// A manifest that cannot be read, or that lists steps outside the kept
		// chain, cannot restore the kept chain.
		backup, err := loader.ReadManifest(ctx, repo, strings.TrimSuffix(name, ".toml"))
		if err != nil || !stepsWithin(backup, chainDir) {
			obsolete = append(obsolete, obj)
		}
	}

	return deleteObjects(ctx, sink, obsolete)
}

func usesPointerLayout(locator Locator) bool {
	manifest, ok := locator.(ManifestLocator)
	if !ok {
		return false
	}
	_, ok = manifest.Fallback.(PointerLocator)
	return ok
}

// checkKeptChain verifies that keepBackupID is the current, complete chain.
func checkKeptChain(ctx context.Context, sink Sink, repo storage.Repository, repoPath, keepBackupID, chainDir string, backups []SinkObject) error {
	latestID, err := PointerLocator{Sink: sink}.findLatestID(ctx, repoPath)
	if err != nil {
		return fmt.Errorf("%w: read LATEST: %w", ErrPruneRejected, err)
	}
	if latestID != keepBackupID {
		return fmt.Errorf("%w: the latest backup is %q, not %q", ErrPruneRejected, latestID, keepBackupID)
	}

	latest, err := NewManifestLoader(sink).ReadManifest(ctx, repo, latestManifestName)
	if err != nil {
		return fmt.Errorf("%w: read the latest manifest: %w", ErrPruneRejected, err)
	}
	if len(latest.Steps) == 0 || !stepsWithin(latest, chainDir) {
		return fmt.Errorf("%w: the latest manifest does not describe backup %q", ErrPruneRejected, keepBackupID)
	}

	sizes := make(map[string]int64, len(backups))
	for _, obj := range backups {
		sizes[obj.Path] = obj.Size
	}
	for i, step := range latest.Steps {
		refsSize, ok := sizes[step.RefPath]
		if !ok {
			return fmt.Errorf("%w: missing %q", ErrPruneRejected, step.RefPath)
		}
		// Only the full backup is sure to have a bundle: an increment without
		// new objects has none, and neither has an empty repository.
		if _, ok := sizes[step.BundlePath]; i == 0 && refsSize > 0 && !ok {
			return fmt.Errorf("%w: missing %q", ErrPruneRejected, step.BundlePath)
		}
	}

	return nil
}

func stepsWithin(backup *Backup, chainDir string) bool {
	for _, step := range backup.Steps {
		for _, p := range []string{step.BundlePath, step.RefPath, step.CustomHooksPath} {
			if p != "" && !strings.HasPrefix(p, chainDir) {
				return false
			}
		}
	}
	return true
}

func deleteObjects(ctx context.Context, sink Sink, objects []SinkObject) (PruneStats, error) {
	var stats PruneStats
	for _, obj := range objects {
		if err := sink.Delete(ctx, obj.Path); err != nil {
			return stats, fmt.Errorf("prune backups: %w", err)
		}
		stats.Objects++
		stats.Bytes += obj.Size
	}
	return stats, nil
}
