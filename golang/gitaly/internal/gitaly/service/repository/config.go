package repository

import (
	"context"
	"io"
	"os"
	"path/filepath"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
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
