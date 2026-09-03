package commit

import (
	"bytes"
	"io"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

func TestCommitsStatsSuccess(t *testing.T) {
	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	tests := []struct {
		desc                 string
		revision             string
		oid                  string
		additions, deletions int32
	}{
		{
			desc:      "multiple changes, multiple files",
			revision:  "test-do-not-touch",
			oid:       "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
			additions: 27,
			deletions: 59,
		},
		{
			desc:      "multiple changes, multiple files, reference by commit ID",
			revision:  "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
			oid:       "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
			additions: 27,
			deletions: 59,
		},
		{
			desc:      "merge commit",
			revision:  "60ecb67",
			oid:       "60ecb67744cb56576c30214ff52294f8ce2def98",
			additions: 1,
			deletions: 0,
		},
		{
			desc:      "binary file",
			revision:  "ae73cb0",
			oid:       "ae73cb07c9eeaf35924a10f713b364d32b2dd34f",
			additions: 0,
			deletions: 0,
		},
		{
			desc:      "initial commit",
			revision:  "1a0b36b3",
			oid:       "1a0b36b3cdad1d2ee32457c102a8c0b7056fa863",
			additions: 43,
			deletions: 0,
		},
		{
			desc:      "rename file",
			revision:  "372ab6950519549b14d220271ee2322caa44d4eb",
			oid:       "372ab6950519549b14d220271ee2322caa44d4eb",
			additions: 32,
			deletions: 26,
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			stream, err := client.CommitsStats(ctx)
			require.NoError(t, err)
			require.NoError(t, stream.Send(&gitalypb.CommitsStatsRequest{Repository: repo, CommitIds: [][]byte{[]byte(tc.oid)}}))
			require.NoError(t, stream.CloseSend())

			resp, err := stream.Recv()
			require.NoError(t, err)
			assert.Equal(t, tc.oid, resp.Stats[0].GetOid())
			assert.Equal(t, tc.additions, resp.Stats[0].GetAdditions())
			assert.Equal(t, tc.deletions, resp.Stats[0].GetDeletions())
			resp, err = stream.Recv()
			assert.Equal(t, err, io.EOF)
			assert.Nil(t, resp)
		})
	}
}

func TestCommitsStatsFailure(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, repo, repoPath, client := setupCommitServiceWithRepo(ctx, t, true)

	emptyCommitID := bytes.TrimSpace(
		gittest.Exec(t, cfg, "-C", repoPath,
			"commit-tree", "d7c331c3d886abbcd18278a9d87689bf4f0b9868", "-p", "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
		),
	)

	tests := []struct {
		desc     string
		repo     *gitalypb.Repository
		revision []byte
		oid      string
		err      error
	}{
		{
			desc:     "repo not found",
			repo:     &gitalypb.Repository{StorageName: repo.GetStorageName(), RelativePath: "bar.git"},
			revision: []byte("test-do-not-touch"),
			oid:      "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
			err:      structerr.New("%w", storage.NewRepositoryNotFoundError(cfg.Storages[0].Name, "bar.git")),
		},
		{
			desc:     "storage not found",
			repo:     &gitalypb.Repository{StorageName: "foo", RelativePath: "bar.git"},
			revision: []byte("test-do-not-touch"),
			oid:      "899d3d27b04690ac1cd9ef4d8a74fde0667c57f1",
			err:      structerr.NewInvalidArgument("%w", storage.NewStorageNotFoundError("foo")),
		},
		{
			desc:     "ref not found",
			repo:     repo,
			revision: []byte("non/existing"),
			oid:      "1111111111111111111111111111111111111111",
			err:      structerr.New("EOF"),
		},
		{
			desc:     "invalid revision",
			repo:     repo,
			revision: []byte("--outpu=/meow"),
			oid:      "--outpu=/meow",
			err:      structerr.New("EOF"),
		},
		{
			desc:     "empty commit",
			repo:     repo,
			revision: emptyCommitID,
			oid:      string(emptyCommitID),
			err:      structerr.New("EOF"),
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			stream, err := client.CommitsStats(ctx)
			require.NoError(t, err)
			require.NoError(t, stream.Send(&gitalypb.CommitsStatsRequest{Repository: tc.repo, CommitIds: [][]byte{[]byte(tc.oid)}}))
			require.NoError(t, stream.CloseSend())

			resp, err := stream.Recv()
			testhelper.RequireGrpcError(t, err, tc.err)
			require.Nil(t, resp)
		})
	}
}
