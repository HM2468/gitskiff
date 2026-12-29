package operations

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	gitupdateref "gitskiff.dev/gitaly/v15/internal/git/updateref"
	"gitskiff.dev/gitaly/v15/internal/gitaly/hook/updateref"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// UserCherryPick tries to perform a cherry-pick of a given commit onto a
// branch. See the protobuf documentation for details.
func (s *Server) UserCherryPick(ctx context.Context, req *gitalypb.UserCherryPickRequest) (*gitalypb.UserCherryPickResponse, error) {
	if err := validateCherryPickRequest(s.locator, req); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	quarantineDir, quarantineRepo, err := s.quarantinedRepo(ctx, req.GetRepository())
	if err != nil {
		return nil, err
	}

	startRevision, err := s.fetchStartRevision(ctx, quarantineRepo, req)
	if err != nil {
		return nil, err
	}

	repoHadBranches, err := quarantineRepo.HasBranches(ctx)
	if err != nil {
		return nil, structerr.NewInternal("has branches: %w", err)
	}

	committerSignature, err := git.SignatureFromRequest(req)
	if err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	var newrev git.ObjectID
	if req.GetCommit() != nil { //nolint:staticcheck // deprecated request fields still accepted
		if newrev, err = s.cherryPick(ctx, quarantineRepo, startRevision, committerSignature, &gitalypb.UserCherryPickRequest_Commit{
			Id:      req.GetCommit().GetId(), //nolint:staticcheck // deprecated request fields still accepted
			Message: req.GetMessage(),        //nolint:staticcheck // deprecated request fields still accepted
		}); err != nil {
			return nil, err
		}
	} else {
		newrev = startRevision
		for _, commit := range req.GetCommits() {
			if newrev, err = s.cherryPick(ctx, quarantineRepo, newrev, committerSignature, &gitalypb.UserCherryPickRequest_Commit{
				Id:      commit.GetId(),
				Message: commit.GetMessage(),
			}); err != nil {
				return nil, err
			}
		}
	}

	referenceName := git.NewReferenceNameFromBranchName(string(req.GetBranchName()))
	branchCreated := false
	var oldrev git.ObjectID

	objectHash, err := quarantineRepo.ObjectHash(ctx)
	if err != nil {
		return nil, structerr.NewInternal("detecting object hash: %w", err)
	}

	oldrev, err = quarantineRepo.ResolveRevision(ctx, referenceName.Revision()+"^{commit}")
	if errors.Is(err, git.ErrReferenceNotFound) {
		branchCreated = true
		oldrev = objectHash.ZeroOID
	} else if err != nil {
		return nil, structerr.NewInvalidArgument("resolve ref: %w", err)
	}

	if req.GetDryRun() {
		newrev = startRevision
	}

	if !branchCreated {
		ancestor, err := quarantineRepo.IsAncestor(ctx, oldrev.Revision(), newrev.Revision())
		if err != nil {
			return nil, structerr.NewInternal("checking for ancestry: %w", err)
		}
		if !ancestor {
			return nil, structerr.NewFailedPrecondition("cherry-pick: branch diverged").WithDetail(
				&gitalypb.UserCherryPickError{
					Error: &gitalypb.UserCherryPickError_TargetBranchDiverged{
						TargetBranchDiverged: &gitalypb.NotAncestorError{
							ParentRevision: []byte(oldrev.Revision()),
							ChildRevision:  []byte(newrev),
						},
					},
				},
			)
		}
	}

	if err := s.updateReferenceWithHooks(ctx, req.GetRepository(), req.GetUser(), quarantineDir, referenceName, newrev, oldrev); err != nil {
		var customHookErr updateref.CustomHookError
		if errors.As(err, &customHookErr) {
			return nil, structerr.NewFailedPrecondition("access check failed").WithDetail(
				&gitalypb.UserCherryPickError{
					Error: &gitalypb.UserCherryPickError_AccessCheck{
						AccessCheck: &gitalypb.AccessCheckError{
							ErrorMessage: strings.TrimSuffix(customHookErr.Error(), "\n"),
						},
					},
				},
			)
		}

		// Losing the compare-and-swap on the branch tip means somebody else moved
		// the branch while we were computing the cherry-pick. That is a failed
		// precondition of the request, not a fault of the server.
		var mismatchingStateErr gitupdateref.MismatchingStateError
		if errors.As(err, &mismatchingStateErr) {
			return nil, structerr.NewFailedPrecondition("update reference with hooks: %w", err)
		}

		return nil, structerr.NewInternal("update reference with hooks: %w", err)
	}

	return &gitalypb.UserCherryPickResponse{
		BranchUpdate: &gitalypb.OperationBranchUpdate{
			CommitId:      newrev.String(),
			BranchCreated: branchCreated,
			RepoCreated:   !repoHadBranches,
			RefName:       referenceName.String(),
			Newrev:        newrev.String(),
			Oldrev:        oldrev.String(),
		},
	}, nil
}

func (s *Server) cherryPick(ctx context.Context, quarantineRepo *localrepo.Repo, startRevision git.ObjectID, committerSignature git.Signature, commit *gitalypb.UserCherryPickRequest_Commit) (git.ObjectID, error) {
	cherryCommit, err := quarantineRepo.ReadCommit(ctx, git.Revision(commit.GetId()))
	if err != nil {
		if errors.Is(err, localrepo.ErrObjectNotFound) {
			return "", structerr.NewNotFound("cherry-pick: commit lookup: commit not found: %q", commit.GetId())
		}
		return "", fmt.Errorf("cherry pick: %w", err)
	}
	cherryDate := cherryCommit.GetAuthor().GetDate().AsTime()
	loc, err := time.Parse("-0700", string(cherryCommit.GetAuthor().GetTimezone()))
	if err != nil {
		return "", fmt.Errorf("get cherry commit location: %w", err)
	}
	cherryDate = cherryDate.In(loc.Location())

	// Cherry-pick is implemented using git-merge-tree(1). We
	// "merge" in the changes from the commit that is cherry-picked,
	// compared to it's parent commit (specified as merge base).
	treeOID, err := quarantineRepo.MergeTree(
		ctx,
		startRevision.String(),
		commit.GetId(),
		localrepo.WithMergeBase(git.Revision(commit.GetId()+"^")),
		localrepo.WithConflictingFileNamesOnly(),
	)
	if err != nil {
		var conflictErr *localrepo.MergeTreeConflictError
		if errors.As(err, &conflictErr) {
			conflictingFiles := make([][]byte, 0, len(conflictErr.ConflictingFileInfo))
			for _, conflictingFileInfo := range conflictErr.ConflictingFileInfo {
				conflictingFiles = append(conflictingFiles, []byte(conflictingFileInfo.FileName))
			}

			return "", structerr.NewFailedPrecondition("cherry pick: %w", err).WithDetail(
				&gitalypb.UserCherryPickError{
					Error: &gitalypb.UserCherryPickError_CherryPickConflict{
						CherryPickConflict: &gitalypb.MergeConflictError{
							ConflictingFiles: conflictingFiles,
						},
					},
				},
			)
		}

		return "", fmt.Errorf("cherry-pick command: %w", err)
	}

	oldTree, err := quarantineRepo.ResolveRevision(
		ctx,
		git.Revision(fmt.Sprintf("%s^{tree}", startRevision.String())),
	)
	if err != nil {
		return "", fmt.Errorf("resolve old tree: %w", err)
	}
	if oldTree == treeOID {
		return "", structerr.NewFailedPrecondition("cherry-pick: could not apply because the result was empty").WithDetail(
			&gitalypb.UserCherryPickError{
				Error: &gitalypb.UserCherryPickError_ChangesAlreadyApplied{},
			},
		)
	}

	cfg := localrepo.WriteCommitConfig{
		TreeID:         treeOID,
		Message:        string(commit.GetMessage()),
		Parents:        []git.ObjectID{startRevision},
		AuthorName:     string(cherryCommit.GetAuthor().GetName()),
		AuthorEmail:    string(cherryCommit.GetAuthor().GetEmail()),
		AuthorDate:     cherryDate,
		CommitterName:  committerSignature.Name,
		CommitterEmail: committerSignature.Email,
		CommitterDate:  committerSignature.When,
		GitConfig:      s.gitConfig,
		Sign:           false,
	}

	newrev, err := quarantineRepo.WriteCommit(ctx, cfg)
	if err != nil {
		return "", fmt.Errorf("write commit: %w", err)
	}

	return newrev, err
}

func validateCherryPickRequest(locator storage.Locator, req *gitalypb.UserCherryPickRequest) error {
	if err := locator.ValidateRepository(req.GetRepository()); err != nil {
		return err
	}

	if req.GetUser() == nil {
		return errors.New("empty User")
	}

	if len(req.GetBranchName()) == 0 {
		return errors.New("empty BranchName")
	}

	if req.GetCommits() == nil || len(req.GetCommits()) == 0 {
		if req.GetCommit() == nil { //nolint:staticcheck // deprecated request fields still accepted
			return errors.New("empty Commit")
		}

		if len(req.GetMessage()) == 0 { //nolint:staticcheck // deprecated request fields still accepted
			return errors.New("empty Message")
		}
	} else {
		for _, commit := range req.GetCommits() {
			if commit.GetId() == "" {
				return errors.New("empty Commit")
			}

			if len(commit.GetMessage()) == 0 {
				return errors.New("empty Message")
			}
		}
	}

	return nil
}
