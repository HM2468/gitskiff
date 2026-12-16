package database

import (
	"context"
	"os"
	"strconv"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"
	gormlogger "gorm.io/gorm/logger"

	"gitskiff.dev/lfsd/internal/logx"
)

// These tests run against a real PostgreSQL and drop and recreate its
// tables, so they only run with LFSD_TEST_DSN: a keyword/value DSN
// (host=127.0.0.1 port=5432 user=postgres password=... dbname=lfsd_test
// sslmode=disable) naming a database whose name contains "test" — anything
// else is refused. Never point it at a development or production database.

func testConfig(t *testing.T) Config {
	t.Helper()
	raw := os.Getenv("LFSD_TEST_DSN")
	if raw == "" {
		t.Skip("LFSD_TEST_DSN not set")
	}
	var cfg Config
	for _, kv := range strings.Fields(raw) {
		k, v, ok := strings.Cut(kv, "=")
		require.True(t, ok, "LFSD_TEST_DSN entry %q is not key=value", kv)
		switch k {
		case "host":
			cfg.Host = v
		case "port":
			port, err := strconv.Atoi(v)
			require.NoError(t, err)
			cfg.Port = port
		case "user":
			cfg.User = v
		case "password":
			cfg.Password = v
		case "dbname":
			cfg.Name = v
		case "sslmode":
			cfg.SSLMode = v
		}
	}
	require.Contains(t, cfg.Name, "test", "refusing to run against database %q", cfg.Name)
	return cfg
}

// start opens the database the way lfsd does at startup, migration included.
func start(t *testing.T, cfg Config) *DB {
	t.Helper()
	db, err := New(context.Background(), logx.NewNoopLogger(), cfg)
	require.NoError(t, err)
	t.Cleanup(func() {
		sqlDB, _ := db.db.DB()
		_ = sqlDB.Close()
	})
	return db
}

// openRaw returns a plain connection for arranging and inspecting the schema.
func openRaw(t *testing.T, cfg Config) *gorm.DB {
	t.Helper()
	raw, err := gorm.Open(postgres.Open(cfg.dsn()), &gorm.Config{
		Logger:                 gormlogger.Default.LogMode(gormlogger.Silent),
		SkipDefaultTransaction: true,
	})
	require.NoError(t, err)
	t.Cleanup(func() {
		sqlDB, _ := raw.DB()
		_ = sqlDB.Close()
	})
	return raw
}

func dropTables(t *testing.T, raw *gorm.DB) {
	t.Helper()
	require.NoError(t, raw.Exec(`DROP TABLE IF EXISTS repo_objects, objects`).Error)
}

// makeLegacy turns a freshly migrated database into one from before
// repositories were keyed by id: every link carries an owner/repo path and
// nothing else, exactly as the old schema had it.
func makeLegacy(t *testing.T, raw *gorm.DB) {
	t.Helper()
	for _, stmt := range []string{
		`ALTER TABLE repo_objects DROP COLUMN repo_id`,
		`ALTER TABLE repo_objects ADD COLUMN repo_name text NOT NULL`,
		`CREATE UNIQUE INDEX idx_repo_objects_repo_name_object_id ON repo_objects (repo_name, object_id)`,
	} {
		require.NoError(t, raw.Exec(stmt).Error, stmt)
	}
}

// columnState reports whether repo_objects has the column and whether it
// accepts NULL.
func columnState(t *testing.T, raw *gorm.DB, column string) (exists, nullable bool) {
	t.Helper()
	rows, err := raw.Raw(
		`SELECT is_nullable FROM information_schema.columns WHERE table_name = 'repo_objects' AND column_name = ?`, column,
	).Rows()
	require.NoError(t, err)
	defer func() { _ = rows.Close() }()
	if !rows.Next() {
		return false, false
	}
	var isNullable string
	require.NoError(t, rows.Scan(&isNullable))
	return true, isNullable == "YES"
}

// legacyObject inserts a verified object with one legacy link per name.
func legacyObject(t *testing.T, raw *gorm.DB, oid string, names ...string) {
	t.Helper()
	var id int64
	require.NoError(t, raw.Raw(`
INSERT INTO objects (oid, size, object_uri, repo_count, created_at, verified_at)
VALUES (?, 100, ?, ?, now(), now())
RETURNING id`, oid, "mem://"+oid, len(names)).Row().Scan(&id))
	for _, name := range names {
		require.NoError(t, raw.Exec(
			`INSERT INTO repo_objects (repo_name, object_id, created_at) VALUES (?, ?, now())`, name, id,
		).Error)
	}
}

func repoCount(t *testing.T, raw *gorm.DB, oid string) int64 {
	t.Helper()
	var count int64
	require.NoError(t, raw.Raw(`SELECT repo_count FROM objects WHERE oid = ?`, oid).Row().Scan(&count))
	return count
}

func legacyLinkCount(t *testing.T, raw *gorm.DB) (count int64) {
	t.Helper()
	require.NoError(t, raw.Raw(`SELECT count(*) FROM repo_objects WHERE repo_id IS NULL`).Row().Scan(&count))
	return count
}

func linkCount(t *testing.T, raw *gorm.DB, repoID int64) (count int64) {
	t.Helper()
	require.NoError(t, raw.Raw(`SELECT count(*) FROM repo_objects WHERE repo_id = ?`, repoID).Row().Scan(&count))
	return count
}

const (
	oidA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	oidB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	oidC = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
)

func TestFreshDatabaseKeysLinksByRepositoryID(t *testing.T) {
	cfg := testConfig(t)
	raw := openRaw(t, cfg)
	dropTables(t, raw)
	db := start(t, cfg)
	ctx := context.Background()

	exists, nullable := columnState(t, raw, "repo_name")
	assert.False(t, exists, "no legacy column on a fresh database")
	exists, nullable = columnState(t, raw, "repo_id")
	require.True(t, exists)
	assert.False(t, nullable, "repo_id is NOT NULL from the start")

	_, err := db.LinkObject(ctx, 12, oidA, 100, "mem://a")
	require.NoError(t, err)
	_, err = db.GetRepoObjectByOID(ctx, 12, oidA)
	require.NoError(t, err)
	_, err = db.GetRepoObjectByOID(ctx, 13, oidA)
	require.ErrorIs(t, err, ErrObjectNotFound)

	// Nothing to backfill or finalize
	legacyColumn, legacyLinks, unresolved, repos, err := db.LegacyRepoLinks(ctx)
	require.NoError(t, err)
	assert.False(t, legacyColumn)
	assert.Zero(t, legacyLinks)
	assert.Empty(t, unresolved)
	assert.Equal(t, []IDCount{{RepoID: 12, Links: 1}}, repos)
	dropped, remaining, err := db.FinalizeRepoIDs(ctx)
	require.NoError(t, err)
	assert.False(t, dropped)
	assert.Zero(t, remaining)

	removed, err := db.UnlinkRepo(ctx, 12)
	require.NoError(t, err)
	assert.Equal(t, int64(1), removed)
	assert.Zero(t, repoCount(t, raw, oidA), "the janitor may now delete the object")
}

func TestLegacyLinksAreBackfilledAndFinalized(t *testing.T) {
	cfg := testConfig(t)
	raw := openRaw(t, cfg)
	dropTables(t, raw)
	start(t, cfg)
	makeLegacy(t, raw)
	ctx := context.Background()

	const nameX, nameY, nameZ = "demo-team/lfs-demo-repo", "other/repo", "third/repo"
	legacyObject(t, raw, oidA, nameX)
	legacyObject(t, raw, oidB, nameX, nameY)
	legacyObject(t, raw, oidC, nameZ)

	// Startup on the legacy database prepares the table and leaves the rows alone.
	db := start(t, cfg)
	exists, nullable := columnState(t, raw, "repo_name")
	require.True(t, exists)
	assert.True(t, nullable, "the legacy column accepts rows that no longer write it")
	exists, nullable = columnState(t, raw, "repo_id")
	require.True(t, exists)
	assert.True(t, nullable, "the id column waits for the backfill")
	assert.Equal(t, int64(4), legacyLinkCount(t, raw))

	// Links written from now on carry the id and nothing else.
	_, err := db.LinkObject(ctx, 13, oidA, 100, "mem://a")
	require.NoError(t, err)

	legacyColumn, legacyLinks, unresolved, repos, err := db.LegacyRepoLinks(ctx)
	require.NoError(t, err)
	assert.True(t, legacyColumn)
	assert.Equal(t, int64(4), legacyLinks)
	assert.Equal(t, []NameCount{
		{Name: "demo-team/lfs-demo-repo", Links: 2},
		{Name: "other/repo", Links: 1},
		{Name: "third/repo", Links: 1},
	}, unresolved)
	assert.Equal(t, []IDCount{{RepoID: 13, Links: 1}}, repos)

	// A bad entry is refused before anything moves.
	_, err = db.BackfillRepoIDs(ctx, map[string]int64{nameY: 13, "": 12})
	require.ErrorIs(t, err, ErrInvalidRepoMapping)
	_, err = db.BackfillRepoIDs(ctx, map[string]int64{nameY: 0})
	require.ErrorIs(t, err, ErrInvalidRepoMapping)
	assert.Equal(t, int64(4), legacyLinkCount(t, raw))

	// Both names map to repository 13: A's legacy link is a duplicate of the
	// link written above, B's two legacy links collapse into one. Nothing
	// passes through repo_count = 0 on the way.
	result, err := db.BackfillRepoIDs(ctx, map[string]int64{nameX: 13, nameY: 13})
	require.NoError(t, err)
	assert.Equal(t, BackfillResult{Moved: 1, Duplicates: 2, Recounted: 2}, result)
	assert.Equal(t, int64(2), linkCount(t, raw, 13))
	assert.Equal(t, int64(1), legacyLinkCount(t, raw))
	assert.Equal(t, int64(1), repoCount(t, raw, oidA))
	assert.Equal(t, int64(1), repoCount(t, raw, oidB))

	// Finalizing is refused while the third name has no id yet.
	dropped, remaining, err := db.FinalizeRepoIDs(ctx)
	require.ErrorIs(t, err, ErrLegacyLinksRemain)
	assert.False(t, dropped)
	assert.Equal(t, int64(1), remaining)
	exists, _ = columnState(t, raw, "repo_name")
	assert.True(t, exists, "the legacy column stays until every link has an id")

	result, err = db.BackfillRepoIDs(ctx, map[string]int64{nameZ: 12})
	require.NoError(t, err)
	assert.Equal(t, BackfillResult{Moved: 1, Recounted: 1}, result)
	assert.Zero(t, legacyLinkCount(t, raw))

	dropped, remaining, err = db.FinalizeRepoIDs(ctx)
	require.NoError(t, err)
	assert.True(t, dropped)
	assert.Zero(t, remaining)
	exists, _ = columnState(t, raw, "repo_name")
	assert.False(t, exists)
	exists, nullable = columnState(t, raw, "repo_id")
	require.True(t, exists)
	assert.False(t, nullable, "repo_id is NOT NULL once finalized")

	legacyColumn, legacyLinks, unresolved, repos, err = db.LegacyRepoLinks(ctx)
	require.NoError(t, err)
	assert.False(t, legacyColumn)
	assert.Zero(t, legacyLinks)
	assert.Empty(t, unresolved)
	assert.Equal(t, []IDCount{{RepoID: 12, Links: 1}, {RepoID: 13, Links: 2}}, repos)

	// The next startup keeps the finalized schema as it is.
	start(t, cfg)
	exists, nullable = columnState(t, raw, "repo_id")
	require.True(t, exists)
	assert.False(t, nullable, "a restart does not make repo_id nullable again")
	exists, _ = columnState(t, raw, "repo_name")
	assert.False(t, exists)

	// Links written from now on satisfy the NOT NULL column.
	_, err = db.LinkObject(ctx, 12, oidB, 100, "mem://b")
	require.NoError(t, err)
	assert.Equal(t, int64(2), repoCount(t, raw, oidB))

	removed, err := db.UnlinkRepo(ctx, 13)
	require.NoError(t, err)
	assert.Equal(t, int64(2), removed)
	assert.Zero(t, repoCount(t, raw, oidA))
	assert.Equal(t, int64(1), repoCount(t, raw, oidB), "repository 12 still has B")
	removed, err = db.UnlinkRepo(ctx, 13)
	require.NoError(t, err)
	assert.Zero(t, removed, "unlinking twice is harmless")
}
