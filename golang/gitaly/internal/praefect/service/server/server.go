package server

import (
	"gitlab.com/gitlab-org/gitaly/v15/internal/log"
	"gitlab.com/gitlab-org/gitaly/v15/internal/praefect/config"
	"gitlab.com/gitlab-org/gitaly/v15/internal/praefect/service"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

// Server is a ServerService server
type Server struct {
	gitalypb.UnimplementedServerServiceServer
	conf   config.Config
	logger log.Logger
	conns  service.Connections
}

// NewServer creates a new instance of a grpc ServerServiceServer
func NewServer(conf config.Config, logger log.Logger, conns service.Connections) gitalypb.ServerServiceServer {
	s := &Server{
		conf:   conf,
		conns:  conns,
		logger: logger,
	}

	return s
}
