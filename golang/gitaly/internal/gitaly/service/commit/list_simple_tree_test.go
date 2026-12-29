package commit

import (
	"errors"
	"io"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
)

func TestListSimpleTree_success(t *testing.T) {
	t.Parallel()
	commitID := "d25b6d94034242f3930dfcfeb6d8d9aac3583992"

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	rootEntries := []*gitalypb.TreeEntry{
		{
			Oid:  "fd90a3d2d21d6b4f9bec2c33fb7f49780c55f0d2",
			Path: []byte(".DS_Store"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 12292,
		},
		{
			Oid:  "470ad2fcf1e33798f1afc5781d08e60c40f51e7a",
			Path: []byte(".gitignore"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 231,
		},
		{
			Oid:  "fdaada1754989978413d618ee1fb1c0469d6a664",
			Path: []byte(".gitmodules"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 68,
		},
		{
			Oid:  "c74175afd117781cbc983664339a0f599b5bb34e",
			Path: []byte("CHANGELOG"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 22839,
		},
		{
			Oid:  "c1788657b95998a2f177a4f86d68a60f2a80117f",
			Path: []byte("CONTRIBUTING.md"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 9031,
		},
		{
			Oid:  "50b27c6518be44c42c4d87966ae2481ce895624c",
			Path: []byte("LICENSE"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 1075,
		},
		{
			Oid:  "95d9f0a5e7bb054e9dd3975589b8dfc689e20e88",
			Path: []byte("MAINTENANCE.md"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 1367,
		},
		{
			Oid:  "bf757025c40c62e6ffa6f11d3819c769a76dbe09",
			Path: []byte("PROCESS.md"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 8959,
		},
		{
			Oid:  "faaf198af3a36dbf41961466703cc1d47c61d051",
			Path: []byte("README.md"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 55,
		},
		{
			Oid:  "998707b421c89bd9a3063333f9f728ef3e43d101",
			Path: []byte("VERSION"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
			Size: 10,
		},
		{
			Oid:  "3c122d2b7830eca25235131070602575cf8b41a1",
			Path: []byte("encoding"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "b4a3321157f6e80c42b031ecc9ba79f784c8a557",
			Path: []byte("files"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "6fd00c6336d6385ef6efe553a29107b35d18d380",
			Path: []byte("level-0"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "409f37c4f05865e4fb208c771485f211a22c4c2d",
			Path: []byte("six"),
			Type: gitalypb.TreeEntry_COMMIT,
			Mode: 0o160000,
		},
	}

	filesDirEntries := []*gitalypb.TreeEntry{
		{
			Oid:  "60d7a906c2fd9e4509aeb1187b98d0ea7ce827c9",
			Path: []byte(".DS_Store"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
		},
		{
			Oid:  "2132d150328bd9334cc4e62a16a5d998a7e399b9",
			Path: []byte("flat"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "a1e8f8d745cc87e3a9248358d9352bb7f9a0aeba",
			Path: []byte("html"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "5e147e3af6740ee83103ec2ecdf846cae696edd1",
			Path: []byte("images"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "7853101769f3421725ddc41439c2cd4610e37ad9",
			Path: []byte("js"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "fd581c619bf59cfdfa9c8282377bb09c2f897520",
			Path: []byte("markdown"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "b59dbe4a27371d53e61bf3cb8bef66be53572db0",
			Path: []byte("ruby"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
	}

	recursiveEntries := []*gitalypb.TreeEntry{
		{
			Oid:  "d564d0bc3dd917926892c55e3706cc116d5b165e",
			Path: []byte("level-1-1"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
			Path: []byte("level-1-1/.gitkeep"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
		},
		{
			Oid:  "02366a40d0cde8191e43a8c5b821176c0668522c",
			Path: []byte("level-1-2"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "d564d0bc3dd917926892c55e3706cc116d5b165e",
			Path: []byte("level-1-2/level-2"),
			Type: gitalypb.TreeEntry_TREE,
			Mode: 0o40000,
		},
		{
			Oid:  "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
			Path: []byte("level-1-2/level-2/.gitkeep"),
			Type: gitalypb.TreeEntry_BLOB,
			Mode: 0o100644,
		},
	}

	testCases := []struct {
		description string
		revision    []byte
		long        bool
		recursive   bool
		trees       bool
		entries     []*gitalypb.TreeEntry
		maxCount    int32
	}{
		{
			description: "with root path",
			revision:    []byte(commitID),
			long:        true,
			entries:     rootEntries,
		},
		{
			description: "with a folder",
			revision:    []byte("b4a3321157f6e80c42b031ecc9ba79f784c8a557"),
			trees:       true,
			entries:     filesDirEntries,
		},
		{
			description: "with recursive",
			revision:    []byte("6fd00c6336d6385ef6efe553a29107b35d18d380"),
			recursive:   true,
			trees:       true,
			entries:     recursiveEntries,
		},
		{
			description: "with a blob",
			revision:    []byte("faaf198af3a36dbf41961466703cc1d47c61d051"),
			entries:     nil,
		},
		{
			description: "with max_count",
			revision:    []byte(commitID),
			long:        true,
			entries:     rootEntries[0:5],
			maxCount:    5,
		},
	}

	for _, testCase := range testCases {
		t.Run(testCase.description, func(t *testing.T) {
			request := &gitalypb.ListSimpleTreeRequest{
				Repository: repo,
				Revision:   testCase.revision,
				Long:       testCase.long,
				Recursive:  testCase.recursive,
				Trees:      testCase.trees,
				MaxCount:   testCase.maxCount,
			}

			c, err := client.ListSimpleTree(ctx, request)

			require.NoError(t, err)
			fetchedEntries := listSimpleTreeFromTreeEntryClient(t, c, nil)
			require.Equal(t, testCase.entries, fetchedEntries)
		})
	}
}

func listSimpleTreeFromTreeEntryClient(t *testing.T, client gitalypb.CommitService_ListSimpleTreeClient, expectedError error) []*gitalypb.TreeEntry {
	t.Helper()

	var entries []*gitalypb.TreeEntry

	for {
		resp, err := client.Recv()
		if errors.Is(err, io.EOF) {
			break
		}

		if expectedError == nil {
			require.NoError(t, err)
			entries = append(entries, resp.GetEntries()...)
		} else {
			require.Error(t, expectedError, err)
			break
		}
	}
	return entries
}

func TestListSimpleTree_failure(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	_, repo, _, client := setupCommitServiceWithRepo(ctx, t, true)

	tests := []struct {
		desc     string
		repo     *gitalypb.Repository
		revision []byte
		code     codes.Code
	}{
		{
			desc:     "nil repo",
			repo:     nil,
			revision: []byte("master"),
			code:     codes.InvalidArgument,
		},
		{
			desc:     "empty repo object",
			repo:     &gitalypb.Repository{},
			revision: []byte("master"),
			code:     codes.InvalidArgument,
		},
		{
			desc:     "non-existing repo",
			repo:     &gitalypb.Repository{StorageName: "foo", RelativePath: "bar"},
			revision: []byte("master"),
			code:     codes.InvalidArgument,
		},
		{
			desc:     "invalid revision",
			repo:     repo,
			revision: []byte("--output=/meow"),
			code:     codes.InvalidArgument,
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			rpcRequest := gitalypb.ListSimpleTreeRequest{
				Repository: tc.repo, Revision: tc.revision,
			}

			c, err := client.ListSimpleTree(ctx, &rpcRequest)
			require.NoError(t, err)

			err = drainListSimpleTreeResponse(c)
			testhelper.RequireGrpcCode(t, err, tc.code)
		})
	}
}

func drainListSimpleTreeResponse(c gitalypb.CommitService_ListSimpleTreeClient) error {
	var err error
	for err == nil {
		_, err = c.Recv()
	}
	if errors.Is(err, io.EOF) {
		return nil
	}
	return err
}
