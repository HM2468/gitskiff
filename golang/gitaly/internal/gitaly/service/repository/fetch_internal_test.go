package repository

import (
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper/testcfg"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/metadata"
	"google.golang.org/grpc/status"
)

func TestFetchInternalSuccess(t *testing.T) {
	t.Parallel()

	ctxOuter := testhelper.Context(t)
	cfg, repo, repoPath, client := setupRepositoryService(ctxOuter, t)

	md := testcfg.GitalyServersMetadataFromCfg(t, cfg)
	ctx := metadata.NewOutgoingContext(ctxOuter, md)

	cloneRepo, _ := gittest.CreateRepository(t, ctxOuter, cfg, gittest.CreateRepositoryConfig{
		Seed: gittest.SeedGitLabTest,
	})

	// Ensure there's a new tag to fetch
	gittest.WriteTag(t, cfg, repoPath, "testtag", "master")

	req := &gitalypb.FetchInternalRequest{Repository: cloneRepo, SourceRepository: repo, Timeout: 120, CheckRefsChanged: true}
	resp, err := client.FetchInternal(ctx, req)
	require.NoError(t, err)
	require.NotNil(t, resp)
	require.Equal(t, resp.RefsChanged, true)

	// Ensure that it returns true if we're asked not to check
	req.CheckRefsChanged = false
	resp, err = client.FetchInternal(ctx, req)
	require.NoError(t, err)
	require.NotNil(t, resp)
	require.Equal(t, resp.RefsChanged, true)
}

func TestFetchInternal_withDefaultRefmaps(t *testing.T) {
	t.Parallel()

	ctxOuter := testhelper.Context(t)
	cfg, sourceRepoProto, _, client := setupRepositoryService(ctxOuter, t)

	sourceRepo := localrepo.NewTestRepo(t, cfg, sourceRepoProto)

	targetRepoProto, _ := gittest.CreateRepository(t, ctxOuter, cfg, gittest.CreateRepositoryConfig{
		Seed: gittest.SeedGitLabTest,
	})
	targetRepo := localrepo.NewTestRepo(t, cfg, targetRepoProto)

	md := testcfg.GitalyServersMetadataFromCfg(t, cfg)
	ctx := metadata.NewOutgoingContext(ctxOuter, md)

	require.NoError(t, sourceRepo.UpdateRef(ctx, "refs/heads/foobar", "refs/heads/master", ""))

	// With no refmap given, FetchInternal should fall back to
	// "refs/heads/*:refs/heads/*" and thus mirror what's in the source
	// repository.
	resp, err := client.FetchInternal(ctx, &gitalypb.FetchInternalRequest{
		Repository:       targetRepoProto,
		SourceRepository: sourceRepoProto,
	})
	require.NoError(t, err)
	require.NotNil(t, resp)

	sourceRefs, err := sourceRepo.GetReferences(ctx)
	require.NoError(t, err)
	targetRefs, err := targetRepo.GetReferences(ctx)
	require.NoError(t, err)
	require.Equal(t, sourceRefs, targetRefs)
}

//func TestFetchInternal_transaction(t *testing.T) {
// TODO
//}

func TestFetchInternal_prune(t *testing.T) {
	t.Parallel()

	ctxOuter := testhelper.Context(t)
	cfg, sourceRepo, _, client := setupRepositoryService(ctxOuter, t)

	for _, tc := range []struct {
		desc        string
		request     *gitalypb.FetchInternalRequest
		ref         git.ReferenceName
		shouldExist bool
	}{
		{
			desc: "NoPrune=true should not delete reference matching remote's refspec",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepo,
				NoPrune:          true,
			},
			ref:         "refs/remotes/my-remote/nonexistent",
			shouldExist: true,
		},
		{
			desc: "NoPrune=false should delete reference matching remote's refspec",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepo,
				NoPrune:          false,
			},
			ref:         "refs/remotes/my-remote/nonexistent",
			shouldExist: false,
		},
		{
			desc: "NoPrune=true with explicit Remote should not delete reference",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepo,
				NoPrune:          true,
			},
			ref:         "refs/heads/nonexistent",
			shouldExist: true,
		},
		{
			desc: "NoPrune=false with explicit Remote should delete reference",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepo,
				NoPrune:          false,
			},
			ref:         "refs/heads/nonexistent",
			shouldExist: false,
		},
		{
			desc: "NoPrune=false with explicit Remote should not delete reference outside of refspec",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepo,
				MirrorRefmaps: []string{
					"refs/heads/*:refs/remotes/my-remote/*",
				},
				NoPrune: false,
			},
			ref:         "refs/heads/nonexistent",
			shouldExist: true,
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			targetRepoProto, _ := gittest.CreateRepository(t, ctxOuter, cfg, gittest.CreateRepositoryConfig{
				Seed: gittest.SeedGitLabTest,
			})
			targetRepo := localrepo.NewTestRepo(t, cfg, targetRepoProto)

			md := testcfg.GitalyServersMetadataFromCfg(t, cfg)
			ctx := metadata.NewOutgoingContext(ctxOuter, md)

			require.NoError(t, targetRepo.UpdateRef(ctx, tc.ref, "refs/heads/master", ""))

			tc.request.Repository = targetRepoProto
			resp, err := client.FetchInternal(ctx, tc.request)
			require.NoError(t, err)
			require.NotNil(t, resp)

			hasRevision, err := targetRepo.HasRevision(ctx, tc.ref.Revision())
			require.NoError(t, err)
			require.Equal(t, tc.shouldExist, hasRevision)
		})
	}
}

func TestFetchInternal_force(t *testing.T) {
	t.Parallel()
	ctxOuter := testhelper.Context(t)

	cfg, sourceRepoProto, sourceRepoPath, client := setupRepositoryService(ctxOuter, t)

	md := testcfg.GitalyServersMetadataFromCfg(t, cfg)
	ctx := metadata.NewOutgoingContext(ctxOuter, md)

	sourceRepo := localrepo.NewTestRepo(t, cfg, sourceRepoProto)

	branchOID, err := sourceRepo.ResolveRevision(ctx, "refs/heads/master")
	require.NoError(t, err)

	tagOID, err := sourceRepo.ResolveRevision(ctx, "refs/tags/v1.0.0")
	require.NoError(t, err)

	divergingBranchOID := gittest.WriteCommit(t, cfg, sourceRepoPath, gittest.WithBranch("b1"))
	divergingTagOID := gittest.WriteCommit(t, cfg, sourceRepoPath, gittest.WithBranch("b2"))

	for _, tc := range []struct {
		desc         string
		request      *gitalypb.FetchInternalRequest
		expectedErr  error
		expectedRefs map[git.ReferenceName]git.ObjectID
	}{
		{
			desc: "remote without force fails with diverging refs",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepoProto,
			},
			expectedErr: status.Error(codes.Unknown, "fetch remote: exit status 1"),
			expectedRefs: map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": branchOID,
				"refs/tags/v1.0.0":  tagOID,
			},
		},
		{
			desc: "remote with force updates diverging refs",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepoProto,
				Force:            true,
			},
			expectedRefs: map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": divergingBranchOID,
				"refs/tags/v1.0.0":  divergingTagOID,
			},
		},
		{
			desc: "remote params with force-refmap fails with divergent tag",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepoProto,
				MirrorRefmaps: []string{
					"+refs/heads/master:refs/heads/master",
				},
			},
			// The master branch has been updated to the diverging branch, but the
			// command still fails because we do fetch tags by default, and the tag did
			// diverge.
			expectedErr: status.Error(codes.Unknown, "fetch remote: exit status 1"),
			expectedRefs: map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": divergingBranchOID,
				"refs/tags/v1.0.0":  tagOID,
			},
		},
		{
			desc: "remote params with explicit refmap and force updates divergent tag",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepoProto,
				MirrorRefmaps: []string{
					"refs/heads/master:refs/heads/master",
				},
				Force: true,
			},
			expectedRefs: map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": divergingBranchOID,
				"refs/tags/v1.0.0":  divergingTagOID,
			},
		},
		{
			desc: "remote params with force-refmap and no tags only updates refspec",
			request: &gitalypb.FetchInternalRequest{
				SourceRepository: sourceRepoProto,
				MirrorRefmaps: []string{
					"+refs/heads/master:refs/heads/master",
				},
				NoTags: true,
			},
			expectedRefs: map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": divergingBranchOID,
				"refs/tags/v1.0.0":  tagOID,
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			targetRepoProto, _ := gittest.CreateRepository(t, ctxOuter, cfg, gittest.CreateRepositoryConfig{
				Seed: gittest.SeedGitLabTest,
			})

			targetRepo := localrepo.NewTestRepo(t, cfg, targetRepoProto)

			// We're force-updating a branch and a tag in the source repository to point
			// to a diverging object ID in order to verify that the `force` parameter
			// takes effect.
			require.NoError(t, sourceRepo.UpdateRef(ctx, "refs/heads/master", divergingBranchOID, branchOID))
			require.NoError(t, sourceRepo.UpdateRef(ctx, "refs/tags/v1.0.0", divergingTagOID, tagOID))
			defer func() {
				// Restore references after the current testcase again. Moving
				// source repository setup into the testcases is not easily possible
				// because hosting the gitserver requires the repo path, and we need
				// the URL for our testcases.
				require.NoError(t, sourceRepo.UpdateRef(ctx, "refs/heads/master", branchOID, divergingBranchOID))
				require.NoError(t, sourceRepo.UpdateRef(ctx, "refs/tags/v1.0.0", tagOID, divergingTagOID))
			}()

			tc.request.Repository = targetRepoProto
			_, err := client.FetchInternal(ctx, tc.request)
			testhelper.RequireGrpcError(t, tc.expectedErr, err)

			updatedBranchOID, err := targetRepo.ResolveRevision(ctx, "refs/heads/master")
			require.NoError(t, err)
			updatedTagOID, err := targetRepo.ResolveRevision(ctx, "refs/tags/v1.0.0")
			require.NoError(t, err)

			require.Equal(t, map[git.ReferenceName]git.ObjectID{
				"refs/heads/master": updatedBranchOID,
				"refs/tags/v1.0.0":  updatedTagOID,
			}, tc.expectedRefs)
		})
	}
}

func TestFetchInternalFailure(t *testing.T) {
	t.Parallel()
	ctxOuter := testhelper.Context(t)
	cfg, repo, _, client := setupRepositoryService(ctxOuter, t)

	_, sourceRepoProto, _ := testcfg.BuildWithRepo(t)

	md := testcfg.GitalyServersMetadataFromCfg(t, cfg)
	ctx := metadata.NewOutgoingContext(ctxOuter, md)

	tests := []struct {
		desc   string
		req    *gitalypb.FetchInternalRequest
		code   codes.Code
		errMsg string
	}{
		{
			desc: "no repository",
			req: &gitalypb.FetchInternalRequest{
				Repository:       nil,
				SourceRepository: sourceRepoProto,
				Timeout:          1000,
			},
			code:   codes.InvalidArgument,
			errMsg: "empty Repository",
		},
		{
			desc: "invalid storage",
			req: &gitalypb.FetchInternalRequest{
				Repository: &gitalypb.Repository{
					StorageName:  "invalid",
					RelativePath: "foobar.git",
				},
				SourceRepository: sourceRepoProto,
				Timeout:          1000,
			},
			// the error text is shortened to only a single word as requests to gitaly done via praefect returns different error messages
			code:   codes.Unknown,
			errMsg: "storage name not found",
		},
		{
			desc: "empty source repository",
			req: &gitalypb.FetchInternalRequest{
				Repository:       repo,
				SourceRepository: nil,
				Timeout:          1000,
			},
			code:   codes.InvalidArgument,
			errMsg: "empty Source Repository",
		},
		{
			desc: "invalid source repository storage",
			req: &gitalypb.FetchInternalRequest{
				Repository: repo,
				SourceRepository: &gitalypb.Repository{
					StorageName:  "invalid",
					RelativePath: "foobar.git",
				},
				Timeout: 1000,
			},
			code:   codes.Unknown,
			errMsg: "no storage info for \"invalid\"",
		},
		{
			desc: "source repository not existing repo",
			req: &gitalypb.FetchInternalRequest{
				Repository: repo,
				SourceRepository: &gitalypb.Repository{
					StorageName:  sourceRepoProto.StorageName,
					RelativePath: "foobar.git",
				},
				MirrorRefmaps: []string{"all_refs"},
				Timeout:       1000,
			},
			code:   codes.Unknown,
			errMsg: "repository not found",
		},
	}
	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			resp, err := client.FetchInternal(ctx, tc.req)
			require.Error(t, err)
			require.Nil(t, resp)

			require.Contains(t, err.Error(), tc.errMsg)
			testhelper.RequireGrpcCode(t, err, tc.code)
		})
	}
}
