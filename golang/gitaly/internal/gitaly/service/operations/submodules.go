package operations

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"path/filepath"
	"strings"

	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/hook/updateref"
	"gitlab.com/gitlab-org/gitaly/v15/internal/log"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"gopkg.in/ini.v1"
)

const (
	legacyErrPrefixInvalidSubmodulePath = "Invalid submodule path"
	userUpdateSubmoduleName             = "UserUpdateSubmodule"
	gitModuleFilePath                   = ".gitmodules"
)

// UserUpdateSubmodule updates a submodule to point to a new commit.
func (s *Server) UserUpdateSubmodule(ctx context.Context, req *gitalypb.UserUpdateSubmoduleRequest) (*gitalypb.UserUpdateSubmoduleResponse, error) {
	if err := s.locator.ValidateRepository(req.GetRepository()); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	quarantineDir, quarantineRepo, err := s.quarantinedRepo(ctx, req.GetRepository())
	if err != nil {
		return nil, err
	}

	objectHash, err := quarantineRepo.ObjectHash(ctx)
	if err != nil {
		return nil, fmt.Errorf("detecting object hash: %w", err)
	}

	if err := validateUserUpdateSubmoduleRequest(objectHash, req); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	branches, err := quarantineRepo.GetBranches(ctx)
	if err != nil {
		return nil, structerr.NewInternal("get branches: %w", err)
	}
	if len(branches) == 0 {
		return &gitalypb.UserUpdateSubmoduleResponse{
			CommitError: "Repository is empty",
		}, nil
	}

	referenceName := git.NewReferenceNameFromBranchName(string(req.GetBranch()))

	var oldOID git.ObjectID
	if expectedOldOID := req.GetExpectedOldOid(); expectedOldOID != "" {
		oldOID, err = objectHash.FromHex(expectedOldOID)
		if err != nil {
			return nil, structerr.NewInvalidArgument("invalid expected old object ID: %w", err).WithMetadata("old_object_id", expectedOldOID)
		}

		oldOID, err = quarantineRepo.ResolveRevision(ctx, git.Revision(fmt.Sprintf("%s^{object}", oldOID)))
		if err != nil {
			return nil, structerr.NewInvalidArgument("cannot resolve expected old object ID: %w", err).
				WithMetadata("old_object_id", expectedOldOID)
		}
	} else {
		oldOID, err = quarantineRepo.ResolveRevision(ctx, referenceName.Revision())
		if err != nil {
			if errors.Is(err, git.ErrReferenceNotFound) {
				return nil, structerr.NewInvalidArgument("Cannot find branch")
			}
			return nil, structerr.NewInternal("resolving revision: %w", err)
		}
	}

	commitID, err := s.updateSubmodule(ctx, quarantineRepo, req)
	if err != nil {
		errStr := strings.TrimSpace(err.Error())

		var resp *gitalypb.UserUpdateSubmoduleResponse
		if strings.Contains(errStr, legacyErrPrefixInvalidSubmodulePath) {
			resp = &gitalypb.UserUpdateSubmoduleResponse{
				CommitError: legacyErrPrefixInvalidSubmodulePath,
			}
			log.Default().
				WithError(err).
				Error("UserUpdateSubmodule: git2go subcommand failure")
		}
		if strings.Contains(errStr, "is already at") {
			resp = &gitalypb.UserUpdateSubmoduleResponse{
				CommitError: errStr,
			}
		} else if strings.Contains(errStr, "already exists") {
			resp = &gitalypb.UserUpdateSubmoduleResponse{
				CommitError: errStr,
			}
		}
		if resp != nil {
			return resp, nil
		}

		return nil, structerr.NewInternal("submodule subcommand: %w", err)
	}

	commitOID, err := objectHash.FromHex(commitID)
	if err != nil {
		return nil, structerr.NewInvalidArgument("cannot parse commit ID: %w", err)
	}

	if err := s.updateReferenceWithHooks(
		ctx,
		req.GetRepository(),
		req.GetUser(),
		quarantineDir,
		referenceName,
		commitOID,
		oldOID,
	); err != nil {
		var customHookErr updateref.CustomHookError
		if errors.As(err, &customHookErr) {
			return &gitalypb.UserUpdateSubmoduleResponse{
				PreReceiveError: customHookErr.Error(),
			}, nil
		}

		var updateRefError updateref.Error
		if errors.As(err, &updateRefError) {
			return &gitalypb.UserUpdateSubmoduleResponse{
				// TODO: this needs to be converted to a structured error, and once done we should stop
				// returning this Ruby-esque error message in favor of the actual error that was
				// returned by `updateReferenceWithHooks()`.
				CommitError: fmt.Sprintf("Could not update %s. Please refresh and try again.", updateRefError.Reference),
			}, nil
		}

		return nil, structerr.NewInternal("updating ref with hooks: %w", err)
	}

	return &gitalypb.UserUpdateSubmoduleResponse{
		BranchUpdate: &gitalypb.OperationBranchUpdate{
			CommitId:      commitID,
			BranchCreated: false,
			RepoCreated:   false,
			RefName:       referenceName.String(),
			Newrev:        commitID,
			Oldrev:        oldOID.String(),
		},
	}, nil
}

func validateUserUpdateSubmoduleRequest(objectHash git.ObjectHash, req *gitalypb.UserUpdateSubmoduleRequest) error {
	if req.GetUser() == nil {
		return errors.New("empty User")
	}

	if len(req.GetBranch()) == 0 {
		return errors.New("empty Branch")
	}

	if len(req.GetSubmodule()) == 0 {
		return errors.New("empty Submodule")
	}

	if len(req.GetCommitMessage()) == 0 {
		return errors.New("empty CommitMessage")
	}

	switch req.GetAction() {
	case gitalypb.UserUpdateSubmoduleRequest_CREATE:
		if req.GetPath() == "" {
			return errors.New("empty path")
		}
		if req.GetUrl() == "" {
			return errors.New("empty Url")
		}
	case gitalypb.UserUpdateSubmoduleRequest_DELETE:
		return nil
	}

	if req.GetCommitSha() == "" {
		return errors.New("empty CommitSha")
	}

	if err := objectHash.ValidateHex(req.GetCommitSha()); err != nil {
		return errors.New("invalid CommitSha")
	}

	return nil
}

func (s *Server) updateSubmodule(ctx context.Context, quarantineRepo *localrepo.Repo, req *gitalypb.UserUpdateSubmoduleRequest) (string, error) {
	fullTree, err := quarantineRepo.ReadTree(
		ctx,
		git.NewReferenceNameFromBranchName(string(req.GetBranch())).Revision(),
		localrepo.WithRecursive(),
	)
	if err != nil {
		if errors.Is(err, git.ErrReferenceNotFound) {
			return "", fmt.Errorf("submodule: %s", legacyErrPrefixInvalidSubmodulePath)
		}

		return "", fmt.Errorf("error reading tree: %w", err)
	}

	switch req.GetAction() {
	case gitalypb.UserUpdateSubmoduleRequest_CREATE:
		if err := s.createSubmodule(fullTree, req); err != nil {
			return "", err
		}
		if err := s.updateGitmoduleFile(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}
	case gitalypb.UserUpdateSubmoduleRequest_DELETE:
		if err := s.deleteSubmodule(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}

		if err := s.updateGitmoduleFile(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}
	case gitalypb.UserUpdateSubmoduleRequest_UPDATE:
		// Update a existed Submodule url/path/commit
		if err := s.updateSubmoduleGit(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}
		if err := s.updateGitmoduleFile(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}
	case gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF:
		if err := s.updateSubmoduleGit(ctx, quarantineRepo, fullTree, req); err != nil {
			return "", err
		}
	default:
		return "", errors.New("unhandled action payload type")
	}

	if err := fullTree.Write(ctx, quarantineRepo); err != nil {
		return "", fmt.Errorf("writing tree: %w", err)
	}

	currentBranchCommit, err := quarantineRepo.ResolveRevision(ctx, git.Revision(req.GetBranch()))
	if err != nil {
		return "", fmt.Errorf("resolving submodule branch: %w", err)
	}

	authorSignature, err := git.SignatureFromRequest(req)
	if err != nil {
		return "", structerr.NewInvalidArgument("%w", err)
	}

	newCommitID, err := quarantineRepo.WriteCommit(ctx, localrepo.WriteCommitConfig{
		Parents:        []git.ObjectID{currentBranchCommit},
		AuthorDate:     authorSignature.When,
		AuthorName:     authorSignature.Name,
		AuthorEmail:    authorSignature.Email,
		CommitterName:  authorSignature.Name,
		CommitterEmail: authorSignature.Email,
		CommitterDate:  authorSignature.When,
		Message:        string(req.GetCommitMessage()),
		TreeID:         fullTree.OID,
	})

	if err != nil {
		return "", fmt.Errorf("creating commit %w", err)
	}

	return string(newCommitID), nil
}

func (s *Server) getGitModuleFile(ctx context.Context, repo *localrepo.Repo, fullTree *localrepo.TreeEntry) (*ini.File, error) {
	entry, err := fullTree.Get(gitModuleFilePath)
	if err != nil {
		if errors.Is(err, localrepo.ErrEntryNotFound) {
			return nil, nil
		}
		return nil, err
	}
	if !entry.IsBlob() {
		return nil, fmt.Errorf("%s inivalid", gitModuleFilePath)
	}

	objectReader, err := s.catfileCache.ObjectReader(ctx, repo)
	if err != nil {
		return nil, err
	}
	blob, err := objectReader.Object(ctx, git.Revision(entry.OID))
	if err != nil {
		return nil, err
	}
	if blob.Size > 10*1024*1024 {
		return nil, fmt.Errorf("%s too large", gitModuleFilePath)
	}
	raw, err := io.ReadAll(blob)
	if err != nil {
		return nil, err
	}

	return ini.LoadSources(ini.LoadOptions{
		AllowNonUniqueSections: true,
	}, raw)
}

func (s *Server) createSubmodule(fullTree *localrepo.TreeEntry, req *gitalypb.UserUpdateSubmoduleRequest) error {
	smPath := req.GetPath()
	if smPath == "" {
		smPath = string(req.GetSubmodule())
	}

	// Check path whether is existed
	if entry, err := fullTree.Get(smPath); err == nil {
		if entry.IsBlob() {
			return indexError{path: smPath, errorType: errFileExists}
		}
		return indexError{path: smPath, errorType: errDirectoryExists}
	}

	return fullTree.Add(smPath, localrepo.TreeEntry{
		Path: filepath.Base(smPath),
		OID:  git.ObjectID(req.GetCommitSha()),
		Mode: "160000",
		Type: localrepo.Submodule,
	})
}

// legacyGit2GoSubmoduleAlreadyAtShaErr is used to maintain backwards
// compatibility with the git2go error.
type legacyGit2GoSubmoduleAlreadyAtShaError struct {
	submodulePath string
	commitSha     string
}

func (l *legacyGit2GoSubmoduleAlreadyAtShaError) Error() string {
	return fmt.Sprintf("The submodule %s is already at %s", l.submodulePath, l.commitSha)
}

func (s *Server) updateSubmoduleGit(ctx context.Context, repo *localrepo.Repo, fullTree *localrepo.TreeEntry, req *gitalypb.UserUpdateSubmoduleRequest) error {
	smFile, err := s.getGitModuleFile(ctx, repo, fullTree)
	if err != nil {
		return err
	} else if smFile == nil {
		smFile = ini.Empty()
	}

	smPath := string(req.GetSubmodule())
	smName := fmt.Sprintf(`submodule "%s"`, smPath)
	smSections, err := smFile.SectionsByName(smName)
	if err != nil {
		return fmt.Errorf("%s: %w", legacyErrPrefixInvalidSubmodulePath, err)
	}

	smSection := smSections[len(smSections)-1]
	if key, err := smSection.GetKey("path"); err == nil {
		smPath = key.String()
	}
	oldUrl := ""
	if key, err := smSection.GetKey("url"); err == nil {
		oldUrl = key.String()
	}

	// Update a existed Subproject commit
	smEntry, err := fullTree.Get(smPath)
	if err != nil {
		return fmt.Errorf("%s: %w", legacyErrPrefixInvalidSubmodulePath, err)
	}

	path := req.GetPath()
	if smPath != path && path != "" {
		if entry, err := fullTree.Get(path); err == nil {
			if entry.IsBlob() {
				return indexError{path: path, errorType: errFileExists}
			}
			return indexError{path: path, errorType: errDirectoryExists}
		}
	}

	if smEntry.Type != localrepo.Submodule {
		return fmt.Errorf("submodule: %s", legacyErrPrefixInvalidSubmodulePath)
	}

	replaceWith := git.ObjectID(req.GetCommitSha())
	if req.GetAction() == gitalypb.UserUpdateSubmoduleRequest_UPDATE_REF {
		return fullTree.Modify(smPath, func(t *localrepo.TreeEntry) error {
			if smEntry.OID == replaceWith {
				return &legacyGit2GoSubmoduleAlreadyAtShaError{
					submodulePath: string(req.GetSubmodule()),
					commitSha:     string(replaceWith),
				}
			}
			t.OID = replaceWith
			return nil
		})
	} else {
		if path == "" {
			return fmt.Errorf("%s: %w", legacyErrPrefixInvalidSubmodulePath, err)
		}
		if smPath == path && smEntry.OID == replaceWith {
			if req.GetUrl() == oldUrl {
				return &legacyGit2GoSubmoduleAlreadyAtShaError{
					submodulePath: string(req.GetSubmodule()),
					commitSha:     string(replaceWith),
				}
			}
			return nil
		}
		if err := fullTree.Delete(smPath); err != nil {
			return err
		}
		return fullTree.Add(path, localrepo.TreeEntry{
			OID:  replaceWith,
			Mode: "160000",
			Path: filepath.Base(path),
			Type: localrepo.Submodule,
		})
	}
}

func (s *Server) deleteSubmodule(ctx context.Context, repo *localrepo.Repo, fullTree *localrepo.TreeEntry, req *gitalypb.UserUpdateSubmoduleRequest) error {
	smFile, err := s.getGitModuleFile(ctx, repo, fullTree)
	if err != nil {
		return err
	} else if smFile == nil {
		smFile = ini.Empty()
	}

	smPath := string(req.GetSubmodule())
	smName := fmt.Sprintf(`submodule "%s"`, smPath)
	smSections, err := smFile.SectionsByName(smName)
	if err != nil {
		return fmt.Errorf("%s", legacyErrPrefixInvalidSubmodulePath)
	}

	smSection := smSections[len(smSections)-1]
	path, err := smSection.GetKey("path")
	if err == nil {
		smPath = path.String()
	}

	smEntry, err := fullTree.Get(smPath)
	if err != nil {
		return nil // No existed such submodule commit, no need to remove
	}

	if smEntry.Type != localrepo.Submodule {
		return fmt.Errorf("%s", legacyErrPrefixInvalidSubmodulePath)
	}

	return fullTree.Delete(smPath)
}

func (s *Server) updateGitmoduleFile(ctx context.Context, repo *localrepo.Repo, fullTree *localrepo.TreeEntry, req *gitalypb.UserUpdateSubmoduleRequest) error {
	exist := true
	smFile, err := s.getGitModuleFile(ctx, repo, fullTree)
	if err != nil {
		return err
	} else if smFile == nil {
		exist = false
		smFile = ini.Empty()
	}

	sectionName := fmt.Sprintf(`submodule "%s"`, req.GetSubmodule())

	switch req.GetAction() {
	case gitalypb.UserUpdateSubmoduleRequest_DELETE:
		smFile.DeleteSection(sectionName)
	case gitalypb.UserUpdateSubmoduleRequest_UPDATE:
		smSections, err := smFile.SectionsByName(sectionName)
		if err == nil {
			smSection := smSections[len(smSections)-1]
			smSection.NewKey("path", req.GetPath())
			smSection.NewKey("url", req.GetUrl())
		}
	default:
		smSection, err := smFile.NewSection(sectionName)
		if err == nil {
			smSection.NewKey("path", req.GetPath())
			smSection.NewKey("url", req.GetUrl())
		}
	}

	// Load ini format configuration
	moduleFileBuffer := new(bytes.Buffer)
	smFile.WriteToIndent(moduleFileBuffer, "\t")

	blobID, err := repo.WriteBlob(ctx, moduleFileBuffer, localrepo.WriteBlobConfig{
		Path: gitModuleFilePath,
	})
	if err != nil {
		return err
	}

	if exist {
		return fullTree.Modify(gitModuleFilePath, func(entry *localrepo.TreeEntry) error {
			entry.OID = blobID
			return nil
		})
	} else {
		return fullTree.Add(gitModuleFilePath, localrepo.TreeEntry{
			OID:  blobID,
			Mode: "100644",
			Path: filepath.Base(gitModuleFilePath),
			Type: localrepo.Blob,
		})
	}
}
