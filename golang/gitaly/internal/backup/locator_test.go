package backup

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestLegacyLocator(t *testing.T) {
	t.Parallel()

	_, repo, _ := testcfg.BuildWithRepo(t)
	l := LegacyLocator{}

	t.Run("Begin/Commit Full", func(t *testing.T) {
		t.Parallel()
		ctx := testhelper.Context(t)

		expected := &Backup{
			Repository:   repo,
			ObjectFormat: git.ObjectHashSHA1.Format,
			Steps: []Step{
				{
					BundlePath:      repo.GetRelativePath() + ".bundle",
					RefPath:         repo.GetRelativePath() + ".refs",
					CustomHooksPath: filepath.Join(repo.GetRelativePath(), "custom_hooks.tar"),
				},
			},
		}

		full := l.BeginFull(ctx, repo, "abc123")
		assert.Equal(t, expected, full)

		require.NoError(t, l.Commit(ctx, full))
	})

	t.Run("FindLatest", func(t *testing.T) {
		t.Parallel()
		ctx := testhelper.Context(t)

		expected := &Backup{
			Repository:   repo,
			ObjectFormat: git.ObjectHashSHA1.Format,
			Steps: []Step{
				{
					BundlePath:      repo.GetRelativePath() + ".bundle",
					RefPath:         repo.GetRelativePath() + ".refs",
					CustomHooksPath: filepath.Join(repo.GetRelativePath(), "custom_hooks.tar"),
				},
			},
		}

		full, err := l.FindLatest(ctx, repo)
		require.NoError(t, err)

		assert.Equal(t, expected, full)
	})
}

func TestPointerLocator(t *testing.T) {
	t.Parallel()

	const backupID = "abc123"

	ctx := testhelper.Context(t)
	_, repo, _ := testcfg.BuildWithRepo(t)

	t.Run("Begin/Commit full", func(t *testing.T) {
		t.Parallel()

		backupPath := testhelper.TempDir(t)
		sink, err := ResolveSink(ctx, backupPath)
		require.NoError(t, err)
		var l Locator = PointerLocator{
			Sink: sink,
		}
		ctx := testhelper.Context(t)

		const expectedIncrement = "001"
		expected := &Backup{
			ID:           backupID,
			Repository:   repo,
			ObjectFormat: git.ObjectHashSHA1.Format,
			Steps: []Step{
				{
					BundlePath:      filepath.Join(repo.GetRelativePath(), backupID, expectedIncrement+".bundle"),
					RefPath:         filepath.Join(repo.GetRelativePath(), backupID, expectedIncrement+".refs"),
					CustomHooksPath: filepath.Join(repo.GetRelativePath(), backupID, expectedIncrement+".custom_hooks.tar"),
				},
			},
		}

		full := l.BeginFull(ctx, repo, backupID)
		assert.Equal(t, expected, full)

		require.NoError(t, l.Commit(ctx, full))

		backupPointer := testhelper.MustReadFile(t, filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"))
		require.Equal(t, backupID, string(backupPointer))

		incrementPointer := testhelper.MustReadFile(t, filepath.Join(backupPath, repo.GetRelativePath(), backupID, "LATEST"))
		require.Equal(t, expectedIncrement, string(incrementPointer))
	})

	t.Run("Begin/Commit incremental", func(t *testing.T) {
		t.Parallel()

		const fallbackBackupID = "fallback123"

		for _, tc := range []struct {
			desc             string
			setup            func(tb testing.TB, ctx context.Context, backupPath string)
			expectedBackupID string
			expectedOffset   int
		}{
			{
				desc:             "no previous backup",
				expectedBackupID: fallbackBackupID,
			},
			{
				desc:             "with previous backup",
				expectedBackupID: "abc123",
				expectedOffset:   1,
				setup: func(tb testing.TB, ctx context.Context, backupPath string) {
					require.NoError(t, os.MkdirAll(filepath.Join(backupPath, repo.GetRelativePath(), "abc123"), 0o700))
					require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"), []byte("abc123"), 0o600))
					require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "abc123", "LATEST"), []byte("001"), 0o600))
				},
			},
		} {
			t.Run(tc.desc, func(t *testing.T) {
				backupPath := testhelper.TempDir(t)
				sink, err := ResolveSink(ctx, backupPath)
				require.NoError(t, err)
				var l Locator = PointerLocator{Sink: sink}
				ctx := testhelper.Context(t)

				if tc.setup != nil {
					tc.setup(t, ctx, backupPath)
				}

				var expected *Backup
				for i := 1; i <= 3; i++ {
					var previousRefPath, expectedIncrement string
					expected = &Backup{
						ID:           fallbackBackupID,
						Repository:   repo,
						ObjectFormat: git.ObjectHashSHA1.Format,
					}

					for incrementID := 1; incrementID <= i+tc.expectedOffset; incrementID++ {
						expectedIncrement = fmt.Sprintf("%03d", incrementID)
						step := Step{
							BundlePath:      filepath.Join(repo.GetRelativePath(), tc.expectedBackupID, expectedIncrement+".bundle"),
							RefPath:         filepath.Join(repo.GetRelativePath(), tc.expectedBackupID, expectedIncrement+".refs"),
							PreviousRefPath: previousRefPath,
							CustomHooksPath: filepath.Join(repo.GetRelativePath(), tc.expectedBackupID, expectedIncrement+".custom_hooks.tar"),
						}
						expected.Steps = append(expected.Steps, step)
						previousRefPath = step.RefPath
					}

					step, err := l.BeginIncremental(ctx, repo, fallbackBackupID)
					require.NoError(t, err)
					require.Equal(t, expected, step)

					require.NoError(t, l.Commit(ctx, step))

					backupPointer := testhelper.MustReadFile(t, filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"))
					require.Equal(t, tc.expectedBackupID, string(backupPointer))

					incrementPointer := testhelper.MustReadFile(t, filepath.Join(backupPath, repo.GetRelativePath(), tc.expectedBackupID, "LATEST"))
					require.Equal(t, expectedIncrement, string(incrementPointer))
				}
			})
		}
	})

	t.Run("FindLatest", func(t *testing.T) {
		t.Parallel()

		t.Run("no fallback", func(t *testing.T) {
			t.Parallel()

			backupPath := testhelper.TempDir(t)
			sink, err := ResolveSink(ctx, backupPath)
			require.NoError(t, err)
			var l Locator = PointerLocator{
				Sink: sink,
			}
			ctx := testhelper.Context(t)

			_, err = l.FindLatest(ctx, repo)
			require.ErrorIs(t, err, ErrDoesntExist)

			require.NoError(t, os.MkdirAll(filepath.Join(backupPath, repo.GetRelativePath(), backupID), 0o755))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"), []byte(backupID), 0o644))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), backupID, "LATEST"), []byte("003"), 0o644))
			expected := &Backup{
				ID:           backupID,
				Repository:   repo,
				ObjectFormat: git.ObjectHashSHA1.Format,
				Steps: []Step{
					{
						BundlePath:      filepath.Join(repo.GetRelativePath(), backupID, "001.bundle"),
						RefPath:         filepath.Join(repo.GetRelativePath(), backupID, "001.refs"),
						CustomHooksPath: filepath.Join(repo.GetRelativePath(), backupID, "001.custom_hooks.tar"),
					},
					{
						BundlePath:      filepath.Join(repo.GetRelativePath(), backupID, "002.bundle"),
						RefPath:         filepath.Join(repo.GetRelativePath(), backupID, "002.refs"),
						PreviousRefPath: filepath.Join(repo.GetRelativePath(), backupID, "001.refs"),
						CustomHooksPath: filepath.Join(repo.GetRelativePath(), backupID, "002.custom_hooks.tar"),
					},
					{
						BundlePath:      filepath.Join(repo.GetRelativePath(), backupID, "003.bundle"),
						RefPath:         filepath.Join(repo.GetRelativePath(), backupID, "003.refs"),
						PreviousRefPath: filepath.Join(repo.GetRelativePath(), backupID, "002.refs"),
						CustomHooksPath: filepath.Join(repo.GetRelativePath(), backupID, "003.custom_hooks.tar"),
					},
				},
			}

			full, err := l.FindLatest(ctx, repo)
			require.NoError(t, err)
			require.Equal(t, expected, full)
		})

		t.Run("fallback", func(t *testing.T) {
			t.Parallel()

			backupPath := testhelper.TempDir(t)
			sink, err := ResolveSink(ctx, backupPath)
			require.NoError(t, err)
			var l Locator = PointerLocator{
				Sink:     sink,
				Fallback: LegacyLocator{},
			}
			ctx := testhelper.Context(t)

			expectedFallback := &Backup{
				Repository:   repo,
				ObjectFormat: git.ObjectHashSHA1.Format,
				Steps: []Step{
					{
						BundlePath:      repo.GetRelativePath() + ".bundle",
						RefPath:         repo.GetRelativePath() + ".refs",
						CustomHooksPath: filepath.Join(repo.GetRelativePath(), "custom_hooks.tar"),
					},
				},
			}

			fallbackFull, err := l.FindLatest(ctx, repo)
			require.NoError(t, err)
			require.Equal(t, expectedFallback, fallbackFull)

			require.NoError(t, os.MkdirAll(filepath.Join(backupPath, repo.GetRelativePath(), backupID), 0o755))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"), []byte(backupID), 0o644))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), backupID, "LATEST"), []byte("001"), 0o644))
			expected := &Backup{
				ID:           backupID,
				Repository:   repo,
				ObjectFormat: git.ObjectHashSHA1.Format,
				Steps: []Step{
					{
						BundlePath:      filepath.Join(repo.GetRelativePath(), backupID, "001.bundle"),
						RefPath:         filepath.Join(repo.GetRelativePath(), backupID, "001.refs"),
						CustomHooksPath: filepath.Join(repo.GetRelativePath(), backupID, "001.custom_hooks.tar"),
					},
				},
			}

			full, err := l.FindLatest(ctx, repo)
			require.NoError(t, err)
			require.Equal(t, expected, full)
		})

		t.Run("invalid backup LATEST", func(t *testing.T) {
			t.Parallel()

			backupPath := testhelper.TempDir(t)
			sink, err := ResolveSink(ctx, backupPath)
			require.NoError(t, err)
			var l Locator = PointerLocator{
				Sink: sink,
			}
			ctx := testhelper.Context(t)

			_, err = l.FindLatest(ctx, repo)
			require.ErrorIs(t, err, ErrDoesntExist)

			require.NoError(t, os.MkdirAll(filepath.Join(backupPath, repo.GetRelativePath()), 0o755))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"), []byte("invalid"), 0o644))
			_, err = l.FindLatest(ctx, repo)
			require.EqualError(t, err, "pointer locator: find latest: find: find latest ID: storage service sink: new reader for \"TestPointerLocator/invalid/LATEST\": doesn't exist")
		})

		t.Run("invalid incremental LATEST", func(t *testing.T) {
			t.Parallel()

			backupPath := testhelper.TempDir(t)
			sink, err := ResolveSink(ctx, backupPath)
			require.NoError(t, err)
			var l Locator = PointerLocator{
				Sink: sink,
			}
			ctx := testhelper.Context(t)

			_, err = l.FindLatest(ctx, repo)
			require.ErrorIs(t, err, ErrDoesntExist)

			require.NoError(t, os.MkdirAll(filepath.Join(backupPath, repo.GetRelativePath(), backupID), 0o755))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), "LATEST"), []byte(backupID), 0o644))
			require.NoError(t, os.WriteFile(filepath.Join(backupPath, repo.GetRelativePath(), backupID, "LATEST"), []byte("invalid"), 0o644))

			_, err = l.FindLatest(ctx, repo)
			require.EqualError(t, err, "pointer locator: find latest: find: determine increment ID: strconv.Atoi: parsing \"invalid\": invalid syntax")
		})
	})
}
