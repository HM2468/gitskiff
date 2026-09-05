package setup

import (
	grpcprometheus "github.com/grpc-ecosystem/go-grpc-prometheus"
	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/blob"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/cleanup"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/commit"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/conflicts"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/diff"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/hook"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/internalgitaly"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/objectpool"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/operations"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/ref"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/remote"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/repository"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/server"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/smarthttp"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service/ssh"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc"
	"google.golang.org/grpc/health"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
	"google.golang.org/grpc/reflection"
)

var (
	smarthttpPackfileNegotiationMetrics = promauto.NewCounterVec(
		prometheus.CounterOpts{
			Namespace: "gitaly",
			Subsystem: "smarthttp",
			Name:      "packfile_negotiation_requests_total",
			Help:      "Total number of features used for packfile negotiations",
		},
		[]string{"git_negotiation_feature"},
	)

	sshPackfileNegotiationMetrics = promauto.NewCounterVec(
		prometheus.CounterOpts{
			Namespace: "gitaly",
			Subsystem: "ssh",
			Name:      "packfile_negotiation_requests_total",
			Help:      "Total number of features used for packfile negotiations",
		},
		[]string{"git_negotiation_feature"},
	)
)

// RegisterAll will register all the known gRPC services on  the provided gRPC service instance.
func RegisterAll(srv *grpc.Server, deps *service.Dependencies) {
	gitalypb.RegisterBlobServiceServer(srv, blob.NewServer(deps))
	gitalypb.RegisterCleanupServiceServer(srv, cleanup.NewServer(deps))
	gitalypb.RegisterCommitServiceServer(srv, commit.NewServer(deps))
	gitalypb.RegisterDiffServiceServer(srv, diff.NewServer(deps))
	gitalypb.RegisterOperationServiceServer(srv, operations.NewServer(deps))
	gitalypb.RegisterRefServiceServer(srv, ref.NewServer(deps))
	gitalypb.RegisterRepositoryServiceServer(srv, repository.NewServer(deps))
	gitalypb.RegisterSSHServiceServer(srv, ssh.NewServer(deps,
		ssh.WithPackfileNegotiationMetrics(sshPackfileNegotiationMetrics),
	))
	gitalypb.RegisterSmartHTTPServiceServer(srv, smarthttp.NewServer(deps,
		smarthttp.WithPackfileNegotiationMetrics(smarthttpPackfileNegotiationMetrics),
	))
	gitalypb.RegisterConflictsServiceServer(srv, conflicts.NewServer(deps))
	gitalypb.RegisterRemoteServiceServer(srv, remote.NewServer(deps))
	gitalypb.RegisterServerServiceServer(srv, server.NewServer(deps))
	gitalypb.RegisterObjectPoolServiceServer(srv, objectpool.NewServer(deps))
	gitalypb.RegisterHookServiceServer(srv, hook.NewServer(deps))
	gitalypb.RegisterInternalGitalyServer(srv, internalgitaly.NewServer(deps))

	healthpb.RegisterHealthServer(srv, health.NewServer())
	reflection.Register(srv)
	grpcprometheus.Register(srv)
}
