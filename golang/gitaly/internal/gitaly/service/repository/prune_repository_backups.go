package repository

import (
	"context"
	"errors"
	"fmt"

	"gitskiff.dev/gitaly/v15/internal/backup"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// PruneRepositoryBackups deletes the server-side backups of a repository that
// are no longer needed, see backup.PruneBackups.
func (s *server) PruneRepositoryBackups(ctx context.Context, in *gitalypb.PruneRepositoryBackupsRequest) (*gitalypb.PruneRepositoryBackupsResponse, error) {
	if s.backupSink == nil || s.backupLocator == nil {
		return nil, structerr.NewFailedPrecondition("prune repository backups: server-side backups are not configured")
	}
	if err := s.validatePruneRepositoryBackupsRequest(in); err != nil {
		return nil, structerr.NewInvalidArgument("prune repository backups: %w", err)
	}

	vanity := in.GetVanityRepository()
	if vanity == nil {
		vanity = in.GetRepository()
	}

	stats, err := backup.PruneBackups(ctx, s.backupSink, s.backupLocator, vanity, in.GetKeepBackupId(), in.GetDeleteAll())
	switch {
	case errors.Is(err, backup.ErrPruneRejected):
		return nil, structerr.NewFailedPrecondition("prune repository backups: %w", err)
	case err != nil:
		return nil, structerr.NewInternal("prune repository backups: %w", err)
	}

	return &gitalypb.PruneRepositoryBackupsResponse{
		DeletedObjects: stats.Objects,
		DeletedBytes:   stats.Bytes,
	}, nil
}

func (s *server) validatePruneRepositoryBackupsRequest(in *gitalypb.PruneRepositoryBackupsRequest) error {
	// The backups of a repository outlive it: they are pruned for good after
	// the repository has been deleted.
	if err := s.locator.ValidateRepository(in.GetRepository(),
		storage.WithSkipRepositoryExistenceCheck(),
	); err != nil {
		return fmt.Errorf("repository: %w", err)
	}
	if in.GetVanityRepository() != nil {
		if err := s.locator.ValidateRepository(in.GetVanityRepository(),
			storage.WithSkipStorageExistenceCheck(),
			storage.WithSkipRepositoryExistenceCheck(),
		); err != nil {
			return fmt.Errorf("vanity repository: %w", err)
		}
	}
	if (in.GetKeepBackupId() == "") == !in.GetDeleteAll() {
		return errors.New("exactly one of keep_backup_id and delete_all must be set")
	}
	return nil
}
