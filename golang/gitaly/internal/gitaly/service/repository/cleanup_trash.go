package repository

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// trashSuffixes are the suffixes Rails appends to a trashed repository name:
// ".del" for deletions, ".trans" for transactional moves.
var trashSuffixes = []string{".del", ".trans"}

// trashEntryTimestamp extracts the Unix timestamp embedded in a trash entry
// name ("<hash>_<random>_<unix-time>.del", the time after the last
// underscore), or false when the name does not match.
func trashEntryTimestamp(name string) (time.Time, bool) {
	for _, suffix := range trashSuffixes {
		if !strings.HasSuffix(name, suffix) {
			continue
		}
		underscore := strings.LastIndexByte(name, '_')
		if underscore < 0 {
			return time.Time{}, false
		}
		seconds, err := strconv.ParseInt(name[underscore+1:len(name)-len(suffix)], 10, 64)
		if err != nil || seconds < 0 {
			return time.Time{}, false
		}
		return time.Unix(seconds, 0), true
	}
	return time.Time{}, false
}

func (s *server) CleanupTrash(in *gitalypb.CleanupTrashRequest, stream gitalypb.RepositoryService_CleanupTrashServer) error {
	if in.GetStorageName() == "" {
		return structerr.NewInvalidArgument("storage name is empty")
	}
	if in.GetRetentionSeconds() < 0 {
		return structerr.NewInvalidArgument("retention seconds must not be negative")
	}

	storagePath, err := s.locator.GetStorageByName(in.GetStorageName())
	if err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	// A missing trash directory simply means nothing was deleted yet.
	entries, err := os.ReadDir(filepath.Join(storagePath, "trash"))
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return structerr.NewInternal("reading trash: %w", err)
	}

	deadline := time.Now().Add(-time.Duration(in.GetRetentionSeconds()) * time.Second)
	for _, entry := range entries {
		timestamp, ok := trashEntryTimestamp(entry.Name())
		// Entries without a parseable timestamp are never guessed at: they
		// are logged and left for an operator to inspect.
		if !ok {
			s.logger.WithError(fmt.Errorf("unparseable trash entry")).WithField("entry", entry.Name()).Warn("CleanupTrash: skipping trash entry")
			continue
		}
		if timestamp.After(deadline) {
			continue
		}

		if err := os.RemoveAll(filepath.Join(storagePath, "trash", entry.Name())); err != nil {
			return structerr.NewInternal("removing trash entry: %w", err)
		}

		if err := stream.Send(&gitalypb.CleanupTrashResponse{
			RelativePath: filepath.Join("trash", entry.Name()),
		}); err != nil {
			return structerr.NewInternal("sending response: %w", err)
		}
	}

	return nil
}
