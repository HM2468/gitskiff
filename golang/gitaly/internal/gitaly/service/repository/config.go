package repository

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"gitlab.com/gitlab-org/gitaly/v15/internal/command"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/transaction"
	"gitlab.com/gitlab-org/gitaly/v15/internal/safe"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"gitlab.com/gitlab-org/gitaly/v15/streamio"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

// GetConfig reads the repository's gitconfig file and returns its contents.
func (s *server) GetConfig(
	request *gitalypb.GetConfigRequest,
	stream gitalypb.RepositoryService_GetConfigServer,
) error {
	repository := request.GetRepository()
	if err := s.locator.ValidateRepository(repository); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}
	repoPath, err := s.locator.GetRepoPath(repository, storage.WithRepositoryVerificationSkipped())
	if err != nil {
		return err
	}

	configPath := filepath.Join(repoPath, "config")

	gitconfig, err := os.Open(configPath)
	if err != nil {
		if os.IsNotExist(err) {
			return structerr.NewNotFound("opening gitconfig: %w", err)
		}
		return structerr.NewInternal("opening gitconfig: %w", err)
	}

	writer := streamio.NewWriter(func(p []byte) error {
		return stream.Send(&gitalypb.GetConfigResponse{
			Data: p,
		})
	})

	if _, err := io.Copy(writer, gitconfig); err != nil {
		return structerr.NewInternal("sending config: %w", err)
	}

	return nil
}

func (s *server) DeleteConfig(ctx context.Context, request *gitalypb.DeleteConfigRequest) (response *gitalypb.DeleteConfigResponse, returnedErr error) {
	repository := request.GetRepository()
	if err := s.locator.ValidateRepository(repository); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	repoPath, err := s.locator.GetRepoPath(repository, storage.WithRepositoryVerificationSkipped())
	if err != nil {
		return nil, err
	}

	writer, err := safe.NewLockingFileWriter(filepath.Join(repoPath, "config"), safe.LockingFileWriterConfig{
		SeedContents: true,
	})
	if err != nil {
		return nil, fmt.Errorf("creating file write: %w", err)
	}
	defer func() {
		if err := writer.Close(); err != nil && returnedErr == nil {
			returnedErr = fmt.Errorf("closing config writer: %w", err)
		}
	}()

	for _, k := range request.Keys {
		// We assume k does not contain any secrets; it is leaked via 'ps'.
		cmd, err := s.gitCmdFactory.New(ctx, repository, gitcmd.Command{
			Name: "config",
			Flags: []gitcmd.Option{
				gitcmd.Flag{Name: "--unset-all"},
				gitcmd.ValueFlag{Name: "--file", Value: writer.Path()},
			},
			Args: []string{k},
		})
		if err != nil {
			return nil, err
		}

		if err := cmd.Wait(); err != nil {
			if code, ok := command.ExitStatus(err); ok && code == 5 {
				// Status code 5 means 'key not in config', see 'git help config'
				continue
			}

			return nil, status.Errorf(codes.Internal, "command failed: %v", err)
		}
	}

	if err := transaction.CommitLockedFile(ctx, s.txManager, writer); err != nil {
		return nil, fmt.Errorf("committing config: %w", err)
	}

	return &gitalypb.DeleteConfigResponse{}, nil
}

func (s *server) SetConfig(ctx context.Context, request *gitalypb.SetConfigRequest) (response *gitalypb.SetConfigResponse, returnedErr error) {
	repository := request.GetRepository()
	if err := s.locator.ValidateRepository(repository); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	repoPath, err := s.locator.GetRepoPath(repository, storage.WithRepositoryVerificationSkipped())
	if err != nil {
		return nil, err
	}

	writer, err := safe.NewLockingFileWriter(filepath.Join(repoPath, "config"), safe.LockingFileWriterConfig{
		SeedContents: true,
	})
	if err != nil {
		return nil, fmt.Errorf("creating file write: %w", err)
	}
	defer func() {
		if err := writer.Close(); err != nil && returnedErr == nil {
			returnedErr = fmt.Errorf("closing config writer: %w", err)
		}
	}()

	for _, el := range request.Entries {
		key, value := el.GetKey(), ""
		switch el.GetValue().(type) {
		case *gitalypb.SetConfigRequest_Entry_ValueStr:
			value = el.GetValueStr()
		case *gitalypb.SetConfigRequest_Entry_ValueInt32:
			value = fmt.Sprintf("%d", el.GetValueInt32())
		case *gitalypb.SetConfigRequest_Entry_ValueBool:
			value = fmt.Sprintf("%t", el.GetValueBool())
		default:
			return nil, status.Error(codes.InvalidArgument, "unknown entry type")
		}

		// We assume k does not contain any secrets; it is leaked via 'ps'.
		cmd, err := s.gitCmdFactory.New(ctx, repository, gitcmd.Command{
			Name: "config",
			Flags: []gitcmd.Option{
				gitcmd.Flag{Name: "--replace-all"},
				gitcmd.ValueFlag{Name: "--file", Value: writer.Path()},
			},
			Args: []string{key, value},
		})
		if err != nil {
			return nil, err
		}

		if err := cmd.Wait(); err != nil {
			if code, ok := command.ExitStatus(err); ok && code == 5 {
				continue
			}

			return nil, status.Errorf(codes.Internal, "command failed: %v", err)
		}
	}

	if err := transaction.CommitLockedFile(ctx, s.txManager, writer); err != nil {
		return nil, fmt.Errorf("committing config: %w", err)
	}

	return &gitalypb.SetConfigResponse{}, nil
}

func (s *server) SetSvnUuidToConfig(ctx context.Context, request *gitalypb.SetSvnUuidToConfigRequest) (*gitalypb.SetSvnUuidToConfigResponse, error) {
	reqRepo := request.GetRepository()
	if reqRepo == nil {
		return nil, status.Error(codes.InvalidArgument, "no repository")
	}

	repoPath, err := s.locator.GetRepoPath(reqRepo)
	if err != nil {
		return nil, err
	}

	uuidPath := filepath.Join(repoPath, "svn.uuid")
	svnUuidFile, err := os.Open(uuidPath)
	if err != nil {
		if os.IsNotExist(err) {
			return &gitalypb.SetSvnUuidToConfigResponse{Message: "Not found svn uuid file"}, nil
		}
		return nil, structerr.NewInternal("opening svn.uuid: %v", err)
	}
	defer svnUuidFile.Close()

	out, err := io.ReadAll(svnUuidFile)
	if err != nil {
		return nil, structerr.NewInternal("ReadAll svn.uuid: %v", err)
	}

	svnUuid := strings.TrimSpace(string(out))
	if len(svnUuid) == 0 {
		return &gitalypb.SetSvnUuidToConfigResponse{Message: "Svn uuid is empty"}, nil
	}

	repo := s.localrepo(reqRepo)
	if err := repo.SetConfig(ctx, "app.svnUuid", svnUuid, s.txManager); err != nil {
		if _, ok := status.FromError(err); ok {
			return nil, err
		}
		return nil, structerr.NewInternal("setting config: %w", err)
	}

	return &gitalypb.SetSvnUuidToConfigResponse{}, nil
}
