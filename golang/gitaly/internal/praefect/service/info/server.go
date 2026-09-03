package info

import (
	"context"
	"errors"
	"fmt"

	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage"
	"gitlab.com/gitlab-org/gitaly/v15/internal/log"
	"gitlab.com/gitlab-org/gitaly/v15/internal/praefect/config"
	"gitlab.com/gitlab-org/gitaly/v15/internal/praefect/datastore"
	"gitlab.com/gitlab-org/gitaly/v15/internal/praefect/service"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

// AssignmentStore is an interface for getting repository host node assignments.
//
// This duplicates the praefect.AssignmentGetter type as it is not possible to import anything from
// `praefect` to `info` packages due to cyclic dependencies.
type AssignmentStore interface {
	// GetHostAssignments returns the names of the storages assigned to host the repository.
	// The primary node must always be assigned.
	GetHostAssignments(ctx context.Context, virtualStorage string, repositoryID int64) ([]string, error)
	// SetReplicationFactor sets a repository's replication factor and returns the current assignments.
	SetReplicationFactor(ctx context.Context, virtualStorage, relativePath string, replicationFactor int) ([]string, error)
}

// PrimaryGetter is an interface for getting a primary of a repository.
//
// This duplicates the praefect.PrimaryGetter type as it is not possible to import anything from
// `praefect` to `info` packages due to cyclic dependencies.
type PrimaryGetter interface {
	// GetPrimary returns the primary storage for a given repository.
	GetPrimary(ctx context.Context, virtualStorage string, repositoryID int64) (string, error)
}

// Server is a InfoService server
type Server struct {
	gitalypb.UnimplementedPraefectInfoServiceServer
	conf            config.Config
	logger          log.Logger
	rs              datastore.RepositoryStore
	assignmentStore AssignmentStore
	conns           service.Connections
	primaryGetter   PrimaryGetter
}

// NewServer creates a new instance of a grpc InfoServiceServer
func NewServer(
	conf config.Config,
	logger log.Logger,
	rs datastore.RepositoryStore,
	assignmentStore AssignmentStore,
	conns service.Connections,
	primaryGetter PrimaryGetter,
) gitalypb.PraefectInfoServiceServer {
	return &Server{
		conf:            conf,
		logger:          logger,
		rs:              rs,
		assignmentStore: assignmentStore,
		conns:           conns,
		primaryGetter:   primaryGetter,
	}
}

// nolint: revive,stylecheck // This is unintentionally missing documentation.
func (s *Server) SetAuthoritativeStorage(ctx context.Context, req *gitalypb.SetAuthoritativeStorageRequest) (*gitalypb.SetAuthoritativeStorageResponse, error) {
	storages := s.conf.StorageNames()[req.VirtualStorage]
	if storages == nil {
		return nil, structerr.NewInvalidArgument("unknown virtual storage: %q", req.VirtualStorage)
	}

	foundStorage := false
	for i := range storages {
		if storages[i] == req.AuthoritativeStorage {
			foundStorage = true
			break
		}
	}

	if !foundStorage {
		return nil, structerr.NewInvalidArgument("unknown authoritative storage: %q", req.AuthoritativeStorage)
	}

	if err := s.rs.SetAuthoritativeReplica(ctx, req.VirtualStorage, req.RelativePath, req.AuthoritativeStorage); err != nil {
		if errors.Is(err, datastore.ErrRepositoryNotFound) {
			return nil, structerr.NewInvalidArgument("repository %q does not exist on virtual storage %q", req.RelativePath, req.VirtualStorage)
		}

		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.SetAuthoritativeStorageResponse{}, nil
}

func (s *Server) SetAuthoritativeStorageWithSync(ctx context.Context, req *gitalypb.SetAuthoritativeStorageWithSyncRequest) (*gitalypb.SetAuthoritativeStorageWithSyncResponse, error) {
	storages := s.conf.StorageNodes(req.VirtualStorage)
	if storages == nil {
		return nil, structerr.NewInvalidArgument("unknown virtual storage: %q", req.VirtualStorage)
	}

	foundStorage := false
	for _, v := range storages {
		if v.Storage == req.AuthoritativeStorage {
			foundStorage = true
			break
		}
	}

	if !foundStorage {
		return nil, structerr.NewInvalidArgument("unknown authoritative storage from conf: %q", req.AuthoritativeStorage)
	}

	repoId, err := s.rs.GetRepositoryID(ctx, req.VirtualStorage, req.RelativePath)
	if err != nil {
		return nil, structerr.NewNotFound("%w", err)
	}

	primary, err := s.primaryGetter.GetPrimary(ctx, req.VirtualStorage, repoId)
	if err != nil {
		return nil, structerr.NewNotFound("%w", err)
	}

	if primary == req.AuthoritativeStorage {
		return &gitalypb.SetAuthoritativeStorageWithSyncResponse{}, nil
	}

	var sourceNode *config.Node
	for _, v := range storages {
		if v.Storage == primary {
			sourceNode = v
		}
	}

	if sourceNode == nil {
		return nil, fmt.Errorf("Not found primary node from config: %s ", primary)
	}

	sourceRepo := &gitalypb.Repository{
		StorageName:  primary,
		RelativePath: req.RelativePath,
	}

	targetRepo := &gitalypb.Repository{
		StorageName:  req.AuthoritativeStorage,
		RelativePath: req.RelativePath,
	}

	conn, ok := s.conns[req.VirtualStorage][req.AuthoritativeStorage]
	if !ok {
		return nil, structerr.NewInvalidArgument("no connection to %q/%q", req.VirtualStorage, req.AuthoritativeStorage)
	}

	replicateRequest := &gitalypb.ReplicateRepositoryRequest{
		Repository: targetRepo,
		Source:     sourceRepo,
	}

	ctx, err = storage.InjectGitalyServers(ctx, sourceNode.Storage, sourceNode.Address, sourceNode.Token)
	if err != nil {
		return nil, fmt.Errorf("inject Gitaly servers into context: %w", err)
	}

	// sync primary to new_primary
	if _, err := gitalypb.NewRepositoryServiceClient(conn).ReplicateRepository(ctx, replicateRequest); err != nil {
		return nil, structerr.NewInvalidArgument("Replicate repository from %q to %q error", primary, req.AuthoritativeStorage)
	}

	// update primary to new_primary
	if err := s.rs.UpdatePrimaryAndSetAuthoritative(ctx, req.VirtualStorage, req.RelativePath, req.AuthoritativeStorage); err != nil {
		if errors.Is(err, datastore.ErrRepositoryNotFound) {
			return nil, structerr.NewNotFound("repository %q does not exist on virtual storage %q", req.RelativePath, req.VirtualStorage)
		}

		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.SetAuthoritativeStorageWithSyncResponse{}, nil
}

func (s *Server) RemoveSecondaryStorage(ctx context.Context, req *gitalypb.RemoveSecondaryStorageRequest) (*gitalypb.RemoveSecondaryStorageResponse, error) {
	if req.VirtualStorage == "" || req.SecondaryStorage == "" || req.RelativePath == "" {
		return nil, structerr.NewInvalidArgument("Missing one of VirtualStorage, SecondaryStorage or RelativePath")
	}

	repoId, err := s.rs.GetRepositoryID(ctx, req.VirtualStorage, req.RelativePath)
	if err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	primary, err := s.primaryGetter.GetPrimary(ctx, req.VirtualStorage, repoId)
	if err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	if req.SecondaryStorage == primary {
		return nil, structerr.NewInvalidArgument("Cannot delete primary storage node: %s", primary)
	}

	err = s.rs.DeleteReplica(ctx, repoId, req.SecondaryStorage)
	if err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.RemoveSecondaryStorageResponse{}, nil
}

func (s *Server) UntrackRepository(ctx context.Context, req *gitalypb.UntrackRepositoryRequest) (*gitalypb.UntrackRepositoryResponse, error) {
	if req.VirtualStorage == "" || req.RelativePath == "" {
		return nil, structerr.NewInvalidArgument("Missing one of VirtualStorage or RelativePath")
	}

	_, _, err := s.rs.DeleteRepository(ctx, req.VirtualStorage, req.RelativePath)
	if err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	return &gitalypb.UntrackRepositoryResponse{}, nil
}
