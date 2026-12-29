package repository

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/featureflag"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
)

// We assume that the combined size of the Git objects in the test
// repository, even in optimally packed state, is greater than this.
const testRepoMinSizeKB = 10000

// getPathSize runs du(1) with the platform's exclude syntax (BSD du on macOS
// rejects --exclude): a failing du is an error, and the temporary packfiles
// are not counted.
func TestGetPathSize(t *testing.T) {
	t.Parallel()

	// 100 KiB of objects and as much again in a temporary packfile
	dir := t.TempDir()
	for _, name := range []string{"objects.pack", "tmp_pack_foo"} {
		require.NoError(t, os.WriteFile(filepath.Join(dir, name), bytes.Repeat([]byte{0}, 100*1024), 0o644))
	}

	size, err := (&server{logger: testhelper.NewLogger(t)}).getPathSize(testhelper.Context(t), dir)
	require.NoError(t, err)
	// The directory entry may be counted on some platforms; the packfile is 100 KiB on
	// every filesystem's blocks, the temporary one included were it not skipped
	require.GreaterOrEqual(t, size, int64(100))
	require.Less(t, size, int64(150))
}

func TestRepositorySize_SuccessfulRequest(t *testing.T) {
	t.Parallel()
	testhelper.NewFeatureSets(featureflag.RevlistForRepoSize).
		Run(t, testSuccessfulRepositorySizeRequest)
}

func testSuccessfulRepositorySizeRequest(t *testing.T, ctx context.Context) {
	_, repo, _, client := setupRepositoryService(ctx, t)

	request := &gitalypb.RepositorySizeRequest{Repository: repo}
	response, err := client.RepositorySize(ctx, request)
	require.NoError(t, err)

	require.True(t,
		response.GetSize() > testRepoMinSizeKB,
		"repository size %d should be at least %d", response.GetSize(), testRepoMinSizeKB,
	)
}

func TestRepositorySixe_FailedRequest(t *testing.T) {
	t.Parallel()
	testhelper.NewFeatureSets(featureflag.RevlistForRepoSize).
		Run(t, testFailedRepositorySizeRequest)
}

func testFailedRepositorySizeRequest(t *testing.T, ctx context.Context) {
	_, client := setupRepositoryServiceWithoutRepo(t)

	testCases := []struct {
		description string
		repo        *gitalypb.Repository
	}{
		{
			description: "Invalid repo",
			repo:        &gitalypb.Repository{StorageName: "fake", RelativePath: "path"},
		},
	}

	for _, testCase := range testCases {
		t.Run(testCase.description, func(t *testing.T) {
			request := &gitalypb.RepositorySizeRequest{
				Repository: testCase.repo,
			}
			_, err := client.RepositorySize(ctx, request)
			testhelper.RequireGrpcCode(t, err, codes.InvalidArgument)
		})
	}
}
