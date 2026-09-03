package operations

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/featureflag"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
	"gitlab.com/gitlab-org/gitaly/v15/internal/helper/text"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/protobuf/types/known/timestamppb"
)

func TestUserUpdateSubmodule_create(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserUpdateSubmodule_create)
}

func testUserUpdateSubmodule_create(t *testing.T, ctx context.Context) {
	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)

	type setupData struct {
		request         *gitalypb.UserUpdateSubmoduleRequest
		requireResponse func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse)
		verify          func(t *testing.T)
		commitID        string
		content         string
		expectedErr     error
	}

	equalResponse := func(expected *gitalypb.UserUpdateSubmoduleResponse) func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse) {
		return func(tb testing.TB, expectedCommitID string, actual *gitalypb.UserUpdateSubmoduleResponse) {
			tb.Helper()
			if expected.GetBranchUpdate() != nil {
				expected.BranchUpdate.CommitId = expectedCommitID
				expected.BranchUpdate.Newrev = expectedCommitID
			}

			testhelper.ProtoEqual(t, expected, actual)
		}
	}

	testCases := []struct {
		desc    string
		subPath string
		branch  string
		setup   func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData
	}{
		{
			desc:    "successful",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Creating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_CREATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath),
				}
			},
		},
		{
			desc:    "successful + nested folder",
			subPath: "foo/sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				content := fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath)
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Mode: "100644", Path: ".gitmodules", Content: content},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("foo/sub"),
						CommitMessage: []byte("Creating Submodule: foo/sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_CREATE,
						Path:          "foo/sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  content + fmt.Sprintf("\n[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "foo/sub", "foo/sub", subRepoPath),
				}
			},
		},
		{
			desc:    "failure path is submodule",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Creating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_CREATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: indexError{path: "sub", errorType: errDirectoryExists}.Error(),
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure path is file",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Mode: "100644", Path: "sub", Content: "foo"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Creating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_CREATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: indexError{path: "sub", errorType: errFileExists}.Error(),
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure path is directory",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "sub", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath,
						[]gittest.TreeEntry{{Path: "foo", Mode: "100644", Content: "bar"}},
					)},
				))

				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Creating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_CREATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: indexError{path: "sub", errorType: errDirectoryExists}.Error(),
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
	}

	for _, tc := range testCases {
		t.Run(tc.desc, func(t *testing.T) {

			subRepoProto, subRepoPath := gittest.CreateRepository(t, ctx, cfg)
			repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

			setupData := tc.setup(repoPath, subRepoPath, repoProto, subRepoProto)

			response, err := client.UserUpdateSubmodule(ctx, setupData.request)
			testhelper.RequireGrpcError(t, setupData.expectedErr, err)

			// If there is no verification function, lets do the default verification of
			// checking if the submodule was updated correctly in the main repo.
			var expectedCommitID string
			if setupData.verify == nil {
				expectedCommitID = text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", string(setupData.request.GetBranch())))

				entry := gittest.Exec(t, cfg, "-C", repoPath, "ls-tree", "-z", fmt.Sprintf("%s^{tree}:", response.GetBranchUpdate().GetCommitId()), tc.subPath)
				parser := localrepo.NewParser(bytes.NewReader(entry), gittest.DefaultObjectHash)
				parsedEntry, err := parser.NextEntry()
				require.NoError(t, err)
				require.Equal(t, tc.subPath, parsedEntry.Path)
				require.Equal(t, setupData.commitID, parsedEntry.OID.String())

				require.Equal(t, setupData.content,
					string(gittest.Exec(t, cfg, "-C", repoPath, "cat-file", "-p", fmt.Sprintf("%s:.gitmodules", response.GetBranchUpdate().GetCommitId()))))
			} else {
				setupData.verify(t)
			}

			if setupData.requireResponse != nil {
				setupData.requireResponse(t, expectedCommitID, response)
				return
			}

			require.Nil(t, response)
		})
	}
}

func TestUserUpdateSubmodule_update(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserUpdateSubmodule_update)
}

func testUserUpdateSubmodule_update(t *testing.T, ctx context.Context) {
	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)

	type setupData struct {
		request         *gitalypb.UserUpdateSubmoduleRequest
		requireResponse func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse)
		verify          func(t *testing.T)
		commitID        string
		content         string
		expectedErr     error
	}

	equalResponse := func(expected *gitalypb.UserUpdateSubmoduleResponse) func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse) {
		return func(tb testing.TB, expectedCommitID string, actual *gitalypb.UserUpdateSubmoduleResponse) {
			tb.Helper()
			if expected.GetBranchUpdate() != nil {
				expected.BranchUpdate.CommitId = expectedCommitID
				expected.BranchUpdate.Newrev = expectedCommitID
			}

			testhelper.ProtoEqual(t, expected, actual)
		}
	}

	testCases := []struct {
		desc    string
		subPath string
		branch  string
		setup   func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData
	}{
		{
			desc:    "successful",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath),
				}
			},
		},
		{
			desc:    "successful + only path",
			subPath: "sub1",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     subCommitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub1",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: subCommitID.String(),
					content:  fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub1", subRepoPath),
				}
			},
		},
		{
			desc:    "successful + only url",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     subCommitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s.new", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: subCommitID.String(),
					content:  fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s.new\n", "sub", "sub", subRepoPath),
				}
			},
		},
		{
			desc:    "successful + nested folder",
			subPath: "foo/sub1",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				content1 := fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath)
				content2 := content1 + fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "foo/sub", "foo/sub", subRepoPath)
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Mode: "100644", Path: ".gitmodules", Content: content2},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
					gittest.TreeEntry{Path: "foo", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath,
						[]gittest.TreeEntry{{OID: subCommitID, Mode: "160000", Path: "sub"}},
					)},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("foo/sub"),
						CommitMessage: []byte("Updating Submodule: foo/sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "foo/sub1",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  content1 + fmt.Sprintf("\n[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "foo/sub", "foo/sub1", subRepoPath),
				}
			},
		},
		{
			desc:    "failure due to same submodule reference",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     subCommitID.String(),
						Branch:        []byte("master"),
						Repository:    repoProto,
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: fmt.Sprintf("The submodule sub is already at %s", subCommitID),
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure path empty",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					commitID: commitID.String(),
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure path is file",
			subPath: "sub1",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
					gittest.TreeEntry{Mode: "100644", Path: "sub1", Content: "foo"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub1",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: indexError{path: "sub1", errorType: errFileExists}.Error(),
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure path is directory",
			subPath: "sub1",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
					gittest.TreeEntry{Path: "sub1", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath,
						[]gittest.TreeEntry{{Path: "foo", Mode: "100644", Content: "bar"}},
					)},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub1",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: indexError{path: "sub1", errorType: errDirectoryExists}.Error(),
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure submodule not exists",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    "foo",
						Content: "bar",
					},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure submodule not exists + .gitmodules exist",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					commitID: commitID.String(),
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure submodule exists + .gitmodules not exist",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					commitID: commitID.String(),
					content:  fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath),
					verify:   func(t *testing.T) {},
				}
			},
		},
	}

	for _, tc := range testCases {
		t.Run(tc.desc, func(t *testing.T) {

			subRepoProto, subRepoPath := gittest.CreateRepository(t, ctx, cfg)
			repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

			setupData := tc.setup(repoPath, subRepoPath, repoProto, subRepoProto)

			response, err := client.UserUpdateSubmodule(ctx, setupData.request)
			testhelper.RequireGrpcError(t, setupData.expectedErr, err)

			// If there is no verification function, lets do the default verification of
			// checking if the submodule was updated correctly in the main repo.
			var expectedCommitID string
			if setupData.verify == nil {
				expectedCommitID = text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", string(setupData.request.GetBranch())))

				entry := gittest.Exec(t, cfg, "-C", repoPath, "ls-tree", "-z", fmt.Sprintf("%s^{tree}:", response.GetBranchUpdate().GetCommitId()), tc.subPath)
				parser := localrepo.NewParser(bytes.NewReader(entry), gittest.DefaultObjectHash)
				parsedEntry, err := parser.NextEntry()
				require.NoError(t, err)
				require.Equal(t, tc.subPath, parsedEntry.Path)
				require.Equal(t, setupData.commitID, parsedEntry.OID.String())

				require.Equal(t, setupData.content,
					string(gittest.Exec(t, cfg, "-C", repoPath, "cat-file", "-p", fmt.Sprintf("%s:.gitmodules", response.GetBranchUpdate().GetCommitId()))))
			} else {
				setupData.verify(t)
			}

			if setupData.requireResponse != nil {
				setupData.requireResponse(t, expectedCommitID, response)
				return
			}

			require.Nil(t, response)
		})
	}
}

func TestUserUpdateSubmodule_updateRef(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserUpdateSubmodule_updateRef)
}

func testUserUpdateSubmodule_updateRef(t *testing.T, ctx context.Context) {
	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)

	type setupData struct {
		request         *gitalypb.UserUpdateSubmoduleRequest
		requireResponse func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse)
		verify          func(t *testing.T)
		commitID        string
		expectedErr     error
	}

	equalResponse := func(expected *gitalypb.UserUpdateSubmoduleResponse) func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse) {
		return func(tb testing.TB, expectedCommitID string, actual *gitalypb.UserUpdateSubmoduleResponse) {
			tb.Helper()
			if expected.GetBranchUpdate() != nil {
				expected.BranchUpdate.CommitId = expectedCommitID
				expected.BranchUpdate.Newrev = expectedCommitID
			}

			testhelper.ProtoEqual(t, expected, actual)
		}
	}

	testCases := []struct {
		desc    string
		subPath string
		branch  string
		setup   func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData
	}{
		{
			desc:    "successful",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()}},
					),
					commitID: commitID.String(),
				}
			},
		},
		{
			desc:    "successful + weirdbranch",
			subPath: "sub",
			branch:  "refs/heads/master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("refs/heads/master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("refs/heads/master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
				}
			},
		},
		{
			desc:    "successful + nested folder",
			subPath: "foo/sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "foo/sub", "foo/sub", subRepoPath),
					},
					gittest.TreeEntry{
						Mode: "040000",
						Path: "foo",
						OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
							{OID: subCommitID, Mode: "160000", Path: "sub"},
						}),
					},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("foo/sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
				}
			},
		},
		{
			desc:    "successful with nested folder with duplicate",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{
						Mode: "160000",
						Path: "sub",
						OID:  subCommitID,
					},
					gittest.TreeEntry{
						Mode: "040000",
						Path: "foo",
						OID: gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
							{OID: subCommitID, Mode: "160000", Path: "sub"},
						}),
					},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
				}
			},
		},
		{
			desc:    "uses a quarantined repo",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				// Set up a hook that parses the new object and then aborts the update. Like this, we can
				// assert that the object does not end up in the main repository.
				outputPath := filepath.Join(testhelper.TempDir(t), "output")
				gittest.WriteCustomHook(t, repoPath, "pre-receive", []byte(fmt.Sprintf(
					`#!/bin/sh
					read oldval newval ref &&
					git rev-parse $newval^{commit} >%s &&
					exit 1
				`, outputPath)))

				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: func(tb testing.TB, expectedCommitID string, response *gitalypb.UserUpdateSubmoduleResponse) {
						require.Regexp(tb, `^executing custom hooks: error executing ".+/custom_hooks/pre-receive": exit status 1$`, response.GetPreReceiveError())
						response.PreReceiveError = ""
						testhelper.ProtoEqual(tb, &gitalypb.UserUpdateSubmoduleResponse{}, response)
					},
					commitID: commitID.String(),
					verify: func(t *testing.T) {
						hookOutput := testhelper.MustReadFile(t, outputPath)
						oid, err := gittest.DefaultObjectHash.FromHex(text.ChompBytes(hookOutput))
						require.NoError(t, err)

						repo := localrepo.NewTestRepo(t, cfg, repoProto)
						exists, err := repo.HasRevision(ctx, oid.Revision()+"^{commit}")
						require.NoError(t, err)
						require.False(t, exists, "quarantined commit should have been discarded")
					},
				}
			},
		},
		{
			desc:    "failure due to empty repository",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("%w", storage.ErrRepositoryNotSet),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty user",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("empty User"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty submodule",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						Repository:    repoProto,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("empty Submodule"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty sha",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						Repository:    repoProto,
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("empty CommitSha"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to invalid sha",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						Repository:    repoProto,
						CommitSha:     "foobar",
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("invalid CommitSha"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty branch",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Repository:    repoProto,
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("empty Branch"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty commit message",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:       gittest.TestUser,
						CommitSha:  commitID.String(),
						Repository: repoProto,
						Branch:     []byte("master"),
						Submodule:  []byte("sub"),
						Action:     gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("empty CommitMessage"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to invalid branch",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("foobar"),
						Repository:    repoProto,
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					expectedErr: structerr.NewInvalidArgument("Cannot find branch"),
					verify:      func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to invalid submodule",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Repository:    repoProto,
						Submodule:     []byte("foobar"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: "Invalid submodule path",
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to invalid submodule path",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     string(commitID),
						Branch:        []byte("master"),
						Repository:    repoProto,
						Submodule:     []byte("foobar/does/not/exist"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: "Invalid submodule path",
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to same submodule reference",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     subCommitID.String(),
						Branch:        []byte("master"),
						Repository:    repoProto,
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: fmt.Sprintf("The submodule sub is already at %s", subCommitID),
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to submodule path not pointing to a submodule",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				commitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    "VERSION",
						Content: "version string",
					},
				))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("VERSION"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: "Invalid submodule path",
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure due to empty repository",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						User:          gittest.TestUser,
						CommitSha:     subCommitID.String(),
						Branch:        []byte("master"),
						Repository:    repoProto,
						Submodule:     []byte("foobar"),
						CommitMessage: []byte("Updating Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: "Repository is empty",
					}),
					verify: func(t *testing.T) {},
				}
			},
		},
	}

	for _, tc := range testCases {
		t.Run(tc.desc, func(t *testing.T) {

			subRepoProto, subRepoPath := gittest.CreateRepository(t, ctx, cfg)
			repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

			setupData := tc.setup(repoPath, subRepoPath, repoProto, subRepoProto)

			response, err := client.UserUpdateSubmodule(ctx, setupData.request)
			testhelper.RequireGrpcError(t, setupData.expectedErr, err)

			// If there is no verification function, lets do the default verification of
			// checking if the submodule was updated correctly in the main repo.
			var expectedCommitID string
			if setupData.verify == nil {
				expectedCommitID = text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", string(setupData.request.GetBranch())))

				entry := gittest.Exec(t, cfg, "-C", repoPath, "ls-tree", "-z", fmt.Sprintf("%s^{tree}:", response.GetBranchUpdate().GetCommitId()), tc.subPath)
				parser := localrepo.NewParser(bytes.NewReader(entry), gittest.DefaultObjectHash)
				parsedEntry, err := parser.NextEntry()
				require.NoError(t, err)
				require.Equal(t, tc.subPath, parsedEntry.Path)
				require.Equal(t, setupData.commitID, parsedEntry.OID.String())
			} else {
				setupData.verify(t)
			}

			if setupData.requireResponse != nil {
				setupData.requireResponse(t, expectedCommitID, response)
				return
			}

			require.Nil(t, response)
		})
	}
}

func TestUserUpdateSubmodule_delete(t *testing.T) {
	t.Parallel()

	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserUpdateSubmodule_delete)
}

func testUserUpdateSubmodule_delete(t *testing.T, ctx context.Context) {
	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)

	type setupData struct {
		request         *gitalypb.UserUpdateSubmoduleRequest
		requireResponse func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse)
		verify          func(t *testing.T)
		commitID        string
		content         string
		expectedErr     error
	}

	equalResponse := func(expected *gitalypb.UserUpdateSubmoduleResponse) func(testing.TB, string, *gitalypb.UserUpdateSubmoduleResponse) {
		return func(tb testing.TB, expectedCommitID string, actual *gitalypb.UserUpdateSubmoduleResponse) {
			tb.Helper()
			if expected.GetBranchUpdate() != nil {
				expected.BranchUpdate.CommitId = expectedCommitID
				expected.BranchUpdate.Newrev = expectedCommitID
			}

			testhelper.ProtoEqual(t, expected, actual)
		}
	}

	testCases := []struct {
		desc    string
		subPath string
		branch  string
		setup   func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData
	}{
		{
			desc:    "successful",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Deleting Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_DELETE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  "",
				}
			},
		},
		{
			desc:    "successful + nested folder",
			subPath: "foo/sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				content1 := fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "sub", "sub", subRepoPath)
				content2 := content1 + fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl  = file://%s\n", "foo/sub", "foo/sub", subRepoPath)
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				oldCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Mode: "100644", Path: ".gitmodules", Content: content2},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
					gittest.TreeEntry{Path: "foo", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath,
						[]gittest.TreeEntry{{OID: subCommitID, Mode: "160000", Path: "sub"}},
					)},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("foo/sub"),
						CommitMessage: []byte("Deleting Submodule: foo/sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_DELETE,
						Path:          "foo/sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						BranchUpdate: &gitalypb.OperationBranchUpdate{RefName: "refs/heads/master", Oldrev: oldCommitID.String()},
					}),
					commitID: commitID.String(),
					content:  content1,
				}
			},
		},
		{
			desc:    "failure submodule not exist",
			subPath: "nonexistent",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{
						Mode:    "100644",
						Path:    ".gitmodules",
						Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
					},
					gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("nonexistent"),
						CommitMessage: []byte("Deleting Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_DELETE,
						Path:          "nonexistent",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure submodule is file",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Mode: "100644", Path: "sub", Content: "foo"},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Deleting Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_DELETE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
		{
			desc:    "failure submodule is directory",
			subPath: "sub",
			branch:  "master",
			setup: func(repoPath, subRepoPath string, repoProto, subRepoProto *gitalypb.Repository) setupData {
				subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
				gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
					gittest.TreeEntry{Path: "sub", Mode: "040000", OID: gittest.WriteTree(t, cfg, repoPath,
						[]gittest.TreeEntry{{Path: "foo", Mode: "100644", Content: "bar"}},
					)},
				))
				commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

				return setupData{
					request: &gitalypb.UserUpdateSubmoduleRequest{
						Repository:    repoProto,
						User:          gittest.TestUser,
						CommitSha:     commitID.String(),
						Branch:        []byte("master"),
						Submodule:     []byte("sub"),
						CommitMessage: []byte("Deleting Submodule: sub"),
						Action:        gitalypb.UserUpdateSubmoduleRequest_DELETE,
						Path:          "sub",
						Url:           fmt.Sprintf("file://%s", subRepoPath),
					},
					requireResponse: equalResponse(&gitalypb.UserUpdateSubmoduleResponse{
						CommitError: legacyErrPrefixInvalidSubmodulePath,
					}),
					commitID: commitID.String(),
					verify:   func(t *testing.T) {},
				}
			},
		},
	}

	for _, tc := range testCases {
		t.Run(tc.desc, func(t *testing.T) {

			subRepoProto, subRepoPath := gittest.CreateRepository(t, ctx, cfg)
			repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

			setupData := tc.setup(repoPath, subRepoPath, repoProto, subRepoProto)

			response, err := client.UserUpdateSubmodule(ctx, setupData.request)
			testhelper.RequireGrpcError(t, setupData.expectedErr, err)

			// If there is no verification function, lets do the default verification of
			// checking if the submodule was updated correctly in the main repo.
			var expectedCommitID string
			if setupData.verify == nil {
				expectedCommitID = text.ChompBytes(gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", string(setupData.request.GetBranch())))

				entry := gittest.Exec(t, cfg, "-C", repoPath, "ls-tree", "-z", fmt.Sprintf("%s^{tree}:", response.GetBranchUpdate().GetCommitId()), tc.subPath)
				parser := localrepo.NewParser(bytes.NewReader(entry), gittest.DefaultObjectHash)
				parsedEntry, err := parser.NextEntry()
				require.Error(t, err, io.EOF)
				require.Nil(t, parsedEntry)

				require.Equal(t, setupData.content,
					string(gittest.Exec(t, cfg, "-C", repoPath, "cat-file", "-p", fmt.Sprintf("%s:.gitmodules", response.GetBranchUpdate().GetCommitId()))))
			} else {
				setupData.verify(t)
			}

			if setupData.requireResponse != nil {
				setupData.requireResponse(t, expectedCommitID, response)
				return
			}

			require.Nil(t, response)
		})
	}
}

func TestUserUpdateSubmoduleQuarantine(t *testing.T) {
	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testUserUpdateSubmoduleQuarantine)
}

func testUserUpdateSubmoduleQuarantine(t *testing.T, ctx context.Context) {
	t.Parallel()

	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)

	_, subRepoPath := gittest.CreateRepository(t, ctx, cfg)
	repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg)

	subCommitID := gittest.WriteCommit(t, cfg, subRepoPath)
	gittest.WriteCommit(t, cfg, repoPath, gittest.WithBranch("master"), gittest.WithTreeEntries(
		gittest.TreeEntry{
			Mode:    "100644",
			Path:    ".gitmodules",
			Content: fmt.Sprintf("[submodule %q]\n\tpath = %s\n\turl = file://%s", "sub", "sub", subRepoPath),
		},
		gittest.TreeEntry{OID: subCommitID, Mode: "160000", Path: "sub"},
	))
	commitID := gittest.WriteCommit(t, cfg, subRepoPath, gittest.WithParents(subCommitID))

	// Set up a hook that parses the new object and then aborts the update. Like this, we can
	// assert that the object does not end up in the main repository.
	outputPath := filepath.Join(testhelper.TempDir(t), "output")
	gittest.WriteCustomHook(t, repoPath, "pre-receive", []byte(fmt.Sprintf(
		`#!/bin/sh
		read oldval newval ref &&
		git rev-parse $newval^{commit} >%s &&
		exit 1
	`, outputPath)))

	response, err := client.UserUpdateSubmodule(ctx, &gitalypb.UserUpdateSubmoduleRequest{
		Repository:    repoProto,
		User:          gittest.TestUser,
		Submodule:     []byte("sub"),
		CommitSha:     commitID.String(),
		Branch:        []byte("master"),
		CommitMessage: []byte("Update Submodule message"),
		Timestamp:     &timestamppb.Timestamp{Seconds: 12345},
		Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
		Path:          "sub",
		Url:           fmt.Sprintf("file://%s", subRepoPath),
	})
	require.NoError(t, err)
	require.NotNil(t, response)
	require.NotEmpty(t, response.GetPreReceiveError())

	hookOutput := testhelper.MustReadFile(t, outputPath)
	oid, err := git.NewObjectIDFromHex(text.ChompBytes(hookOutput))
	require.NoError(t, err)

	repo := localrepo.NewTestRepo(t, cfg, repoProto)
	exists, err := repo.HasRevision(ctx, oid.Revision()+"^{commit}")
	require.NoError(t, err)
	require.False(t, exists, "quarantined commit should have been discarded")
}

func TestFailedUserUpdateSubmoduleRequestDueToValidations(t *testing.T) {
	testhelper.NewFeatureSets(
		featureflag.GPGSigning,
	).Run(t, testFailedUserUpdateSubmoduleRequestDueToValidations)
}

func testFailedUserUpdateSubmoduleRequestDueToValidations(t *testing.T, ctx context.Context) {
	t.Parallel()

	ctx, cfg, client := setupOperationsServiceWithoutRepo(t, ctx)
	repo, _ := gittest.CreateRepository(t, ctx, cfg)

	testCases := []struct {
		desc    string
		request *gitalypb.UserUpdateSubmoduleRequest
		code    codes.Code
	}{
		{
			desc: "repository not set",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    nil,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "db54006ff1c999fd485af44581dabe9b6c85a701",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "empty User",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          nil,
				Submodule:     []byte("six"),
				CommitSha:     "db54006ff1c999fd485af44581dabe9b6c85a701",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "empty Submodule",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     nil,
				CommitSha:     "db54006ff1c999fd485af44581dabe9b6c85a701",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "empty CommitSha",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "invalid CommitSha",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "foobar",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "invalid CommitSha",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "db54006ff1c999fd485a",
				Branch:        []byte("some-branch"),
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "empty Branch",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "db54006ff1c999fd485af44581dabe9b6c85a701",
				Branch:        nil,
				CommitMessage: []byte("Update Submodule message"),
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
		{
			desc: "empty CommitMessage",
			request: &gitalypb.UserUpdateSubmoduleRequest{
				Repository:    repo,
				User:          gittest.TestUser,
				Submodule:     []byte("six"),
				CommitSha:     "db54006ff1c999fd485af44581dabe9b6c85a701",
				Branch:        []byte("some-branch"),
				CommitMessage: nil,
				Action:        gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF,
			},
			code: codes.InvalidArgument,
		},
	}

	for _, testCase := range testCases {
		t.Run(testCase.desc, func(t *testing.T) {
			_, err := client.UserUpdateSubmodule(ctx, testCase.request)
			testhelper.RequireGrpcCode(t, err, testCase.code)
			require.Contains(t, err.Error(), testCase.desc)
		})
	}
}
