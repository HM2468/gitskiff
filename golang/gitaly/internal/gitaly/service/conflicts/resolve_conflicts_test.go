package conflicts

import (
	"context"
	"crypto/sha1"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/featureflag"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/config"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
	"gitlab.com/gitlab-org/gitaly/v15/internal/helper/text"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper/testcfg"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/metadata"
	"google.golang.org/protobuf/types/known/timestamppb"
)

func TestResolveConflicts(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testResolveConflicts)
}

func testResolveConflicts(t *testing.T, ctx context.Context) {
	type setupData struct {
		cfg                  config.Cfg
		requestHeader        *gitalypb.ResolveConflictsRequest_Header
		requestsFilesJSON    []*gitalypb.ResolveConflictsRequest_FilesJson
		client               gitalypb.ConflictsServiceClient
		repo                 *gitalypb.Repository
		repoPath             string
		expectedContent      map[string]map[string][]byte
		expectedCommitAuthor *gitalypb.CommitAuthor
		expectedResponse     *gitalypb.ResolveConflictsResponse
		expectedError        error
		skipCommitCheck      bool
		additionalChecks     func()
	}

	conflictResolutionCommitMessage := "Solve conflicts"
	defaultUser := gittest.TestUser
	defaultTimestamp := &timestamppb.Timestamp{Seconds: 1234567890}
	defaultCommitAuthor := &gitalypb.CommitAuthor{
		Name:     []byte("Jane Doe"),
		Email:    []byte("janedoe@gitlab.com"),
		Date:     defaultTimestamp,
		Timezone: []byte(gittest.TimezoneOffset),
	}

	for _, tc := range []struct {
		desc  string
		setup func(testing.TB, context.Context) setupData
	}{
		{
			"no conflict present",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "b", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "c", Mode: "100644", Content: "acai"}))

				filesJSON, err := json.Marshal([]map[string]interface{}{})
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "4bdcfdc04c23bf66fd921c66b5f5c7fa002bdd4a",
							Newrev:   "4bdcfdc04c23bf66fd921c66b5f5c7fa002bdd4a",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"b": []byte("apricot"),
							"c": []byte("acai"),
						},
					},
				}
			},
		},
		{
			"single file conflict, pick ours",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "6908849bd9abaf5af9c9a9a76f6a623e5d1a0078",
							Newrev:   "6908849bd9abaf5af9c9a9a76f6a623e5d1a0078",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("apricot"),
						},
					},
				}
			},
		},
		{
			"single file conflict, pick theirs",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "origin",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "8b27c2ec72f31773648e47c497f866a4efa069b6",
							Newrev:   "8b27c2ec72f31773648e47c497f866a4efa069b6",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("acai"),
						},
					},
				}
			},
		},
		{
			"single file in directory conflict, pick ours",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "subdir", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
						{Path: "a", Mode: "100644", Content: "apple"},
					})}),
				)

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(
						gittest.TreeEntry{Path: "subdir", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
							{Path: "a", Mode: "100644", Content: "apricot"},
						})}),
				)
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(
						gittest.TreeEntry{Path: "subdir", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
							{Path: "a", Mode: "100644", Content: "acai"},
						})}),
				)

				files := []map[string]interface{}{
					{
						"old_path": "subdir/a",
						"new_path": "subdir/a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("subdir/a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "7f0efc696c28033e7a5fa2d09b2fff137768b1b1",
							Newrev:   "7f0efc696c28033e7a5fa2d09b2fff137768b1b1",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"subdir/a": []byte("apricot"),
						},
					},
				}
			},
		},
		{
			"single file multi conflict",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple\n" + strings.Repeat("filler\n", 10) + "banana"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "apricot\n" + strings.Repeat("filler\n", 10) + "berries",
					}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "acai\n" + strings.Repeat("filler\n", 10) + "birne",
					}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1):   "head",
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 12, 12): "origin",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "40f8b9f20515141cd231ff114d2f2a6ba14d415e",
							Newrev:   "40f8b9f20515141cd231ff114d2f2a6ba14d415e",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("apricot\n" + strings.Repeat("filler\n", 10) + "birne"),
						},
					},
				}
			},
		},
		{
			"multi file multi conflict",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple\n" + strings.Repeat("filler\n", 10) + "banana"},
					gittest.TreeEntry{Path: "b", Mode: "100644", Content: "strawberry"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "apricot\n" + strings.Repeat("filler\n", 10) + "berries",
					}, gittest.TreeEntry{Path: "b", Mode: "100644", Content: "blueberry"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "acai\n" + strings.Repeat("filler\n", 10) + "birne",
					}, gittest.TreeEntry{Path: "b", Mode: "100644", Content: "raspberry"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1):   "head",
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 12, 12): "origin",
						},
					},
					{
						"old_path": "b",
						"new_path": "b",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("b")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "52900e95919a7f7f76a159c78356cef32652e96e",
							Newrev:   "52900e95919a7f7f76a159c78356cef32652e96e",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("apricot\n" + strings.Repeat("filler\n", 10) + "birne"),
							"b": []byte("blueberry"),
						},
					},
				}
			},
		},
		{
			"multi file with move to dir",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple\n" + strings.Repeat("filler\n", 10) + "banana"},
					gittest.TreeEntry{Path: "b", Mode: "100644", Content: "strawberry"},
					gittest.TreeEntry{Path: "c", Mode: "100644", Content: "blue\n" + strings.Repeat("filler\n", 10) + "apple\n"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(
						gittest.TreeEntry{
							Path: "a", Mode: "100644",
							Content: "apricot\n" + strings.Repeat("filler\n", 10) + "berries",
						},
						gittest.TreeEntry{Path: "b", Mode: "100644", Content: "blueberry"},
						gittest.TreeEntry{Path: "c", Mode: "100644", Content: "raw\n" + strings.Repeat("filler\n", 10) + "mango\n"},
					))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(
						gittest.TreeEntry{
							Path: "a", Mode: "100644",
							Content: "acai\n" + strings.Repeat("filler\n", 10) + "birne",
						},
						gittest.TreeEntry{Path: "b", Mode: "100644", Content: "raspberry"},
						gittest.TreeEntry{Path: "subdir", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
							{Path: "c", Mode: "100644", Content: "kiwi\n" + strings.Repeat("filler\n", 10) + "orange\n"},
						})},
					))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1):   "head",
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 12, 12): "origin",
						},
					},
					{
						"old_path": "b",
						"new_path": "b",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("b")), 1, 1): "head",
						},
					},
					{
						"old_path": "c",
						"new_path": "subdir/c",
						"content":  "new content",
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "2bc8f53d777300c77896c88f071c44c5a17955dc",
							Newrev:   "2bc8f53d777300c77896c88f071c44c5a17955dc",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a":        []byte("apricot\n" + strings.Repeat("filler\n", 10) + "birne"),
							"b":        []byte("blueberry"),
							"subdir/c": []byte("new content"),
						},
					},
				}
			},
		},
		{
			"multi file conflict, but missing file resolution",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple\n" + strings.Repeat("filler\n", 10) + "banana"},
					gittest.TreeEntry{Path: "b", Mode: "100644", Content: "strawberry"},
				))

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "apricot\n" + strings.Repeat("filler\n", 10) + "berries",
					}, gittest.TreeEntry{Path: "b", Mode: "100644", Content: "blueberry"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{
						Path: "a", Mode: "100644",
						Content: "acai\n" + strings.Repeat("filler\n", 10) + "birne",
					}, gittest.TreeEntry{Path: "b", Mode: "100644", Content: "raspberry"}))

				files := []map[string]interface{}{
					{
						"old_path": "b",
						"new_path": "b",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("b")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						ResolutionError: "Missing resolutions for the following files: a",
					},
					skipCommitCheck: true,
				}
			},
		},
		{
			"single file conflict, remote repo",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				testcfg.BuildGitalySSH(t, cfg)

				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)
				targetRepo, targetRepoPath := gittest.CreateRepository(tb, ctx, cfg)

				treeEntry := gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}
				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(treeEntry))
				baseCommitID2 := gittest.WriteCommit(tb, cfg, targetRepoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(treeEntry))
				require.Equal(t, baseCommitID, baseCommitID2)

				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, targetRepoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: targetRepo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON[:50]},
						{FilesJson: filesJSON[50:]},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "6908849bd9abaf5af9c9a9a76f6a623e5d1a0078",
							Newrev:   "6908849bd9abaf5af9c9a9a76f6a623e5d1a0078",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("apricot"),
						},
					},
				}
			},
		},
		{
			"single file with only newline",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "\n"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "\n"}))

				files := []map[string]interface{}{}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "96fa3170b46e1904f39a5b5295b19c7891ee3faa",
							Newrev:   "96fa3170b46e1904f39a5b5295b19c7891ee3faa",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("\n"),
						},
					},
				}
			},
		},
		{
			"conflicting newline with embedded character",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "\nA\n"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "\nB\n"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 2, 2): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "44734afe057440ab2f93c93c1bded7137c11381f",
							Newrev:   "44734afe057440ab2f93c93c1bded7137c11381f",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("\nA\n"),
						},
					},
				}
			},
		},
		{
			"conflicting carriage-return newlines",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "A\r\nB\r\nC\r\nD\r\nE\r\n"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "A\r\nB\r\nX\r\nD\r\nE\r\n"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 3, 3): "origin",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "8e64a11ae1ed192a9309f8e69cb1f92cf7bf8f60",
							Newrev:   "8e64a11ae1ed192a9309f8e69cb1f92cf7bf8f60",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("A\r\nB\r\nX\r\nD\r\nE\r\n"),
						},
					},
				}
			},
		},
		{
			"conflict with no trailing newline",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "A\nB"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "X\nB"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: defaultCommitAuthor,
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "acce2ac00069d2c9c48d069392b6cf91fe3f7b97",
							Newrev:   "acce2ac00069d2c9c48d069392b6cf91fe3f7b97",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("A\nB"),
						},
					},
				}
			},
		},
		{
			"conflict with existing conflict markers",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "<<<<<<< HEAD\nA\nB\n======="}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "X\nB"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedError:   structerr.NewInvalidArgument(`resolve: parse conflict for "a": unexpected conflict delimiter`),
					skipCommitCheck: true,
				}
			},
		},
		{
			"invalid OID",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     "conflict-resolvable",
							TheirCommitOid:   "conflict-start",
							SourceBranch:     []byte("ours"),
							TargetBranch:     []byte("theirs"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedError:   structerr.NewInternal("Rugged::InvalidError: unable to parse OID - contains invalid characters"),
					skipCommitCheck: true,
				}
			},
		},
		{
			"resolved content is same as the conflict",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"content":  "<<<<<<< a\napricot\n=======\nacai\n>>>>>>> a\n",
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedResponse: &gitalypb.ResolveConflictsResponse{ResolutionError: "Resolved content has no changes for file a"},
					skipCommitCheck:  true,
				}
			},
		},
		{
			"missing resolution for section",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommitID), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 4, 4): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						ResolutionError: fmt.Sprintf("Missing resolution for section ID: %x_%d_%d", sha1.Sum([]byte("a")), 1, 1),
					},
					skipCommitCheck: true,
				}
			},
		},
		{
			"empty User",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty User"),
				}
			},
		},
		{
			"empty Repository",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("%w", storage.ErrRepositoryNotSet),
				}
			},
		},
		{
			"empty TargetRepository",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:           defaultUser,
							Repository:     repo,
							OurCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid: gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:   []byte("theirs"),
							SourceBranch:   []byte("ours"),
							CommitMessage:  []byte(conflictResolutionCommitMessage),
							Timestamp:      defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty TargetRepository"),
				}
			},
		},
		{
			"empty OurCommitID",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							Repository:       repo,
							TargetRepository: repo,
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty OurCommitOid"),
				}
			},
		},
		{
			"empty TheirCommitID",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty TheirCommitOid"),
				}
			},
		},
		{
			"empty CommitMessage",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty CommitMessage"),
				}
			},
		},
		{
			"empty SourceBranch",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty SourceBranch"),
				}
			},
		},
		{
			"empty TargetBranch",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							User:             defaultUser,
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							Timestamp:        defaultTimestamp,
						},
					},
					skipCommitCheck: true,
					expectedError:   structerr.NewInvalidArgument("empty TargetBranch"),
				}
			},
		},
		{
			"uses quarantine repo",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				testcfg.BuildGitalySSH(t, cfg)
				testcfg.BuildGitalyHooks(t, cfg)

				// We set up a custom "pre-receive" hook which simply prints the commits content to stdout and
				// then exits with an error. Like this, we can both assert that the hook can see the
				// quarantined tag, and it allows us to fail the RPC before we migrate quarantined objects.
				gittest.WriteCustomHook(t, repoPath, "pre-receive", []byte(
					`#!/bin/sh
						read oldval newval ref &&
						git cat-file -p $newval^{commit}:a &&
						exit 1
					`))

				baseCommit := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommit),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("theirs"),
					gittest.WithParents(baseCommit),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "acai"}))

				files := []map[string]interface{}{
					{
						"old_path": "a",
						"new_path": "a",
						"sections": map[string]string{
							fmt.Sprintf("%x_%d_%d", sha1.Sum([]byte("a")), 1, 1): "head",
						},
					},
				}

				filesJSON, err := json.Marshal(files)
				require.NoError(t, err)

				objectsBefore := len(strings.Split(text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-list", "--objects", "--all")), "\n"))

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User:             defaultUser,
							Timestamp:        defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"a": []byte("apple"),
						},
					},
					expectedError:   structerr.NewInternal("running pre-receive hooks: apricot"),
					skipCommitCheck: true,
					additionalChecks: func() {
						objectsAfter := len(strings.Split(text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-list", "--objects", "--all")), "\n"))
						require.Equal(t, objectsBefore, objectsAfter, "No new objects should've been added")
					},
				}
			},
		},
		{
			"no user timezone specified, use UTC",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				baseCommit := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "a", Mode: "100644", Content: "apple"}))
				ourCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommit), gittest.WithBranch("ours"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "b", Mode: "100644", Content: "apricot"}))
				theirCommitID := gittest.WriteCommit(tb, cfg, repoPath, gittest.WithParents(baseCommit), gittest.WithBranch("theirs"),
					gittest.WithTreeEntries(gittest.TreeEntry{Path: "c", Mode: "100644", Content: "acai"}))

				filesJSON, err := json.Marshal([]map[string]interface{}{})
				require.NoError(t, err)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     ourCommitID.String(),
							TheirCommitOid:   theirCommitID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User: &gitalypb.User{
								Name:  []byte("Jane Doe"),
								Email: []byte("janedoe@gitlab.com"),
								GlId:  "user-123",
							},
							Timestamp: defaultTimestamp,
						},
					},
					requestsFilesJSON: []*gitalypb.ResolveConflictsRequest_FilesJson{
						{FilesJson: filesJSON},
					},
					expectedCommitAuthor: &gitalypb.CommitAuthor{
						Name:     []byte("Jane Doe"),
						Email:    []byte("janedoe@gitlab.com"),
						Date:     defaultTimestamp,
						Timezone: []byte("+0000"),
					},
					expectedResponse: &gitalypb.ResolveConflictsResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{
							CommitId: "c1a24387b91ac3b7daee8f42e85c99ca7b97f097",
							Newrev:   "c1a24387b91ac3b7daee8f42e85c99ca7b97f097",
							Oldrev:   ourCommitID.String(),
							RefName:  "refs/heads/ours",
						},
					},
					expectedContent: map[string]map[string][]byte{
						"refs/heads/ours": {
							"b": []byte("apricot"),
							"c": []byte("acai"),
						},
					},
				}
			},
		},
		{
			"invalid user timezone",
			func(tb testing.TB, ctx context.Context) setupData {
				cfg, client := setupConflictsService(tb, nil)
				repo, repoPath := gittest.CreateRepository(tb, ctx, cfg)

				return setupData{
					cfg:      cfg,
					client:   client,
					repoPath: repoPath,
					repo:     repo,
					requestHeader: &gitalypb.ResolveConflictsRequest_Header{
						Header: &gitalypb.ResolveConflictsRequestHeader{
							Repository:       repo,
							TargetRepository: repo,
							OurCommitOid:     gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TheirCommitOid:   gittest.DefaultObjectHash.EmptyTreeOID.String(),
							TargetBranch:     []byte("theirs"),
							SourceBranch:     []byte("ours"),
							CommitMessage:    []byte(conflictResolutionCommitMessage),
							User: &gitalypb.User{
								Name:     []byte("Jane Doe"),
								Email:    []byte("janedoe@gitlab.com"),
								GlId:     "user-123",
								Timezone: "Invalid/Timezone",
							},
							Timestamp: defaultTimestamp,
						},
					},
					expectedError:   structerr.NewInvalidArgument("unknown time zone Invalid/Timezone"),
					skipCommitCheck: true,
				}
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			setup := tc.setup(t, ctx)

			mdGS := testcfg.GitalyServersMetadataFromCfg(t, setup.cfg)
			mdFF, _ := metadata.FromOutgoingContext(ctx)
			ctx = metadata.NewOutgoingContext(ctx, metadata.Join(mdGS, mdFF))

			stream, err := setup.client.ResolveConflicts(ctx)
			require.NoError(t, err)

			require.NoError(t, stream.Send(&gitalypb.ResolveConflictsRequest{ResolveConflictsRequestPayload: setup.requestHeader}))
			for _, req := range setup.requestsFilesJSON {
				require.NoError(t, stream.Send(&gitalypb.ResolveConflictsRequest{ResolveConflictsRequestPayload: req}))
			}

			r, err := stream.CloseAndRecv()
			testhelper.RequireGrpcError(t, setup.expectedError, err)
			testhelper.ProtoEqual(t, setup.expectedResponse, r)

			for branch, pathAndContent := range setup.expectedContent {
				for path, content := range pathAndContent {
					actual := gittest.Exec(t, setup.cfg, "-C", setup.repoPath, "cat-file", "-p", fmt.Sprintf("%s:%s", branch, path))
					require.Equal(t, content, actual)
				}
			}

			if setup.requestHeader.Header != nil && !setup.skipCommitCheck {
				repo := localrepo.NewTestRepo(t, setup.cfg, setup.repo)
				headCommit, err := repo.ReadCommit(ctx, git.Revision(setup.requestHeader.Header.GetSourceBranch()))
				require.NoError(t, err)
				require.Contains(t, headCommit.GetParentIds(), setup.requestHeader.Header.GetOurCommitOid())
				require.Contains(t, headCommit.GetParentIds(), setup.requestHeader.Header.GetTheirCommitOid())
				testhelper.ProtoEqual(t, setup.expectedCommitAuthor, headCommit.GetAuthor())
				testhelper.ProtoEqual(t, setup.expectedCommitAuthor, headCommit.GetCommitter())
				require.Equal(t, string(headCommit.GetSubject()), conflictResolutionCommitMessage)
			}

			if setup.additionalChecks != nil {
				setup.additionalChecks()
			}
		})
	}
}
