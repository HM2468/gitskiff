package database

import (
	"context"
	"sort"

	"github.com/cockroachdb/errors"
	"github.com/lib/pq"
	"gorm.io/gorm"
)

// Repository links are keyed by the gitskiff repos.id. Databases created
// before that keep links keyed by the owner/repo path instead; the
// functions below report, move and finalize those legacy links, and remove
// the links of a repository that is deleted. They are called by lfsd's
// /admin/repo-links and /admin/repos/{rid}/links endpoints, which the Rails
// backfill task and the repository deletion use.

const repoObjectsTable = "repo_objects"

var (
	// ErrLegacyLinksRemain is returned by FinalizeRepoIDs while links
	// without a repository id still exist.
	ErrLegacyLinksRemain = errors.New("database: repository links without a repository id remain")

	// ErrInvalidRepoMapping is returned by BackfillRepoIDs for a mapping
	// entry with an empty name or a repository id that is not positive.
	ErrInvalidRepoMapping = errors.New("database: invalid repository mapping")
)

// NameCount is a group of legacy links: the owner/repo name they are
// keyed by and how many links carry it.
type NameCount struct {
	Name  string `gorm:"column:repo_name" json:"repo_name"`
	Links int64  `gorm:"column:links" json:"links"`
}

// IDCount is the number of links of one repository id.
type IDCount struct {
	RepoID int64 `gorm:"column:repo_id" json:"repo_id"`
	Links  int64 `gorm:"column:links" json:"links"`
}

// LegacyRepoLinks reports the state of the repository-id backfill: whether
// the legacy owner/repo column still exists, how many links are still
// without a repository id, those links grouped by their legacy name, and
// the link count of every repository id. On a database that never had the
// legacy column only the per-repository counts are returned.
func (d *DB) LegacyRepoLinks(ctx context.Context) (legacyColumn bool, legacyLinks int64, unresolved []NameCount, repos []IDCount, err error) {
	if legacyColumn = d.db.Migrator().HasColumn(repoObjectsTable, "repo_name"); legacyColumn {
		err = d.db.WithContext(ctx).Raw(`
SELECT count(*) FROM repo_objects WHERE repo_id IS NULL`).
			Row().Scan(&legacyLinks)
		if err != nil {
			return false, 0, nil, nil, errors.Wrap(err, "count links without repository id")
		}
		if err = d.db.WithContext(ctx).Raw(`
SELECT repo_name, count(*) AS links
FROM repo_objects
WHERE repo_id IS NULL
GROUP BY repo_name
ORDER BY repo_name`).
			Scan(&unresolved).Error; err != nil {
			return false, 0, nil, nil, errors.Wrap(err, "group links by legacy name")
		}
	}
	if err = d.db.WithContext(ctx).Raw(`
SELECT repo_id, count(*) AS links
FROM repo_objects
WHERE repo_id IS NOT NULL
GROUP BY repo_id
ORDER BY repo_id`).
		Scan(&repos).Error; err != nil {
		return false, 0, nil, nil, errors.Wrap(err, "count links by repository")
	}
	return legacyColumn, legacyLinks, unresolved, repos, nil
}

// BackfillResult counts what BackfillRepoIDs did.
type BackfillResult struct {
	Moved      int64 // legacy links set onto their repository id
	Duplicates int64 // legacy links deleted because the repository had the object already
	Recounted  int64 // objects whose repo_count was recomputed
}

// BackfillRepoIDs moves the legacy links of every owner/repo name in
// mapping onto its repository id, in place and in one transaction. A
// legacy link whose object the repository already has is a duplicate and
// is deleted; every other link is updated where it is, never deleted and
// re-inserted, so no object passes through repo_count = 0 between two
// statements — the janitor deletes such an object on sight. The repo_count
// of every object the move touched is recomputed before the transaction
// commits. Mapping entries are validated before anything is touched.
func (d *DB) BackfillRepoIDs(ctx context.Context, mapping map[string]int64) (result BackfillResult, err error) {
	names := make([]string, 0, len(mapping))
	ids := make([]int64, 0, len(mapping))
	for name, rid := range mapping {
		if name == "" || rid <= 0 {
			return result, errors.Wrapf(ErrInvalidRepoMapping, "name %q, repository id %d", name, rid)
		}
		names = append(names, name)
		ids = append(ids, rid)
	}
	if len(names) == 0 {
		return result, nil
	}
	sort.Strings(names)

	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		// Taken before anything moves, so it also covers the objects of
		// deleted duplicates (the surviving link has the repository id).
		var touched []int64
		if err := tx.Raw(`
SELECT DISTINCT object_id
FROM repo_objects
WHERE repo_name = ANY(@names) OR repo_id = ANY(@ids)`,
			map[string]any{"names": pq.Array(names), "ids": pq.Array(ids)},
		).Scan(&touched).Error; err != nil {
			return errors.Wrap(err, "select touched objects")
		}

		for _, name := range names {
			rid := mapping[name]
			res := tx.Exec(`
DELETE FROM repo_objects AS l
USING repo_objects AS r
WHERE l.repo_name = @name
  AND l.repo_id IS NULL
  AND r.repo_id = @rid
  AND r.object_id = l.object_id
  AND r.id <> l.id`,
				map[string]any{"name": name, "rid": rid},
			)
			if res.Error != nil {
				return errors.Wrap(res.Error, "delete duplicate links")
			}
			result.Duplicates += res.RowsAffected

			res = tx.Exec(`
UPDATE repo_objects
SET repo_id = @rid
WHERE repo_name = @name AND repo_id IS NULL`,
				map[string]any{"name": name, "rid": rid},
			)
			if res.Error != nil {
				return errors.Wrap(res.Error, "move legacy links")
			}
			result.Moved += res.RowsAffected
		}

		if len(touched) > 0 {
			res := tx.Exec(`
UPDATE objects
SET repo_count = (SELECT count(*) FROM repo_objects ro WHERE ro.object_id = objects.id)
WHERE id = ANY(@ids)`,
				map[string]any{"ids": pq.Array(touched)},
			)
			if res.Error != nil {
				return errors.Wrap(res.Error, "recount repositories")
			}
			result.Recounted = res.RowsAffected
		}
		return nil
	})
	if err != nil {
		return BackfillResult{}, errors.Wrap(err, "backfill repository ids")
	}
	return result, nil
}

// FinalizeRepoIDs completes the backfill: while links without a repository
// id remain it refuses and returns ErrLegacyLinksRemain with their count;
// otherwise it makes repo_id NOT NULL and drops the legacy owner/repo
// column, in one transaction, and reports that the column was dropped.
// Without the legacy column there is nothing left to do.
func (d *DB) FinalizeRepoIDs(ctx context.Context) (dropped bool, remaining int64, err error) {
	if !d.db.Migrator().HasColumn(repoObjectsTable, "repo_name") {
		return false, 0, nil
	}
	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		if err := tx.Raw(`SELECT count(*) FROM repo_objects WHERE repo_id IS NULL`).
			Row().Scan(&remaining); err != nil {
			return errors.Wrap(err, "count links without repository id")
		}
		if remaining > 0 {
			return errors.WithStack(ErrLegacyLinksRemain)
		}
		if err := tx.Exec(`ALTER TABLE repo_objects ALTER COLUMN repo_id SET NOT NULL`).Error; err != nil {
			return errors.Wrap(err, "make repo_id not null")
		}
		if err := tx.Exec(`ALTER TABLE repo_objects DROP COLUMN repo_name`).Error; err != nil {
			return errors.Wrap(err, "drop legacy repo_name column")
		}
		dropped = true
		return nil
	})
	if err != nil && !errors.Is(err, ErrLegacyLinksRemain) {
		return false, 0, errors.Wrap(err, "finalize repository ids")
	}
	return dropped, remaining, err
}

// UnlinkRepo removes every link of the repository repoID and recomputes
// the repo_count of the objects it had; the janitor then deletes the
// objects no other repository has. Returns the number of links removed.
func (d *DB) UnlinkRepo(ctx context.Context, repoID int64) (removed int64, err error) {
	err = d.db.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var objectIDs []int64
		if err := tx.Raw(`
DELETE FROM repo_objects
WHERE repo_id = @repoID
RETURNING object_id`,
			map[string]any{"repoID": repoID},
		).Scan(&objectIDs).Error; err != nil {
			return errors.Wrap(err, "delete repository links")
		}
		removed = int64(len(objectIDs))
		if len(objectIDs) == 0 {
			return nil
		}
		if err := tx.Exec(`
UPDATE objects
SET repo_count = (SELECT count(*) FROM repo_objects ro WHERE ro.object_id = objects.id)
WHERE id = ANY(@ids)`,
			map[string]any{"ids": pq.Array(objectIDs)},
		).Error; err != nil {
			return errors.Wrap(err, "recount repositories")
		}
		return nil
	})
	if err != nil {
		return 0, errors.Wrap(err, "unlink repository")
	}
	return removed, nil
}
