package git

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestReferenceBackendModernErrors(t *testing.T) {
	for _, backend := range []ReferenceBackend{ReferenceBackendFiles, ReferenceBackendReftables} {
		require.Equal(t, []string{"abc", "refs/heads/main"}, backend.NonCommitObjectRegex.FindStringSubmatch("fatal: trying to write non-commit object abc to branch 'refs/heads/main'\n")[1:])
		require.Equal(t, []string{"refs/heads/main", "abc"}, backend.NonExistentObjectRegex.FindStringSubmatch("fatal: trying to write ref 'refs/heads/main' with nonexistent object abc\n")[1:])
		for _, prefix := range []string{"fatal: prepare: ", "fatal: prepare: cannot lock ref 'refs/heads/main/child': "} {
			matches := backend.ReferenceExistsConflictRegex.FindStringSubmatch(prefix + "'refs/heads/main' exists; cannot create 'refs/heads/main/child'\n")
			require.Len(t, matches, 3)
			require.Equal(t, []string{"refs/heads/main", "refs/heads/main/child"}, matches[1:])
		}
	}
}
