package housekeeping

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

func TestFindTemporaryObjectDirectories(t *testing.T) {
	repo := t.TempDir()
	objects := filepath.Join(repo, "objects")
	require.NoError(t, os.Mkdir(objects, 0o700))
	old := time.Now().Add(-73 * time.Hour)
	for _, name := range []string{"tmp_objdir-incoming-old", "tmp_objdir-repack-old", "tmp_objdir-incoming-new", "pack"} {
		path := filepath.Join(objects, name)
		require.NoError(t, os.Mkdir(path, 0o700))
		if name != "tmp_objdir-incoming-new" {
			require.NoError(t, os.Chtimes(path, old, old))
		}
	}
	outside := t.TempDir()
	require.NoError(t, os.Symlink(outside, filepath.Join(objects, "tmp_objdir-symlink")))
	require.NoError(t, os.WriteFile(filepath.Join(objects, "tmp_objdir-file"), nil, 0o600))
	paths, err := findTemporaryObjectDirectories(context.Background(), repo)
	require.NoError(t, err)
	require.ElementsMatch(t, []string{filepath.Join(objects, "tmp_objdir-incoming-old"), filepath.Join(objects, "tmp_objdir-repack-old")}, paths)
}
