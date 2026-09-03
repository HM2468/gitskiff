package hook

import (
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	gitalyhook "gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/hook"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/service"
	"gitlab.com/gitlab-org/gitaly/v15/internal/log"
	"gitlab.com/gitlab-org/gitaly/v15/internal/streamcache"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

type server struct {
	gitalypb.UnimplementedHookServiceServer
	logger           log.Logger
	manager          gitalyhook.Manager
	gitCmdFactory    gitcmd.CommandFactory
	packObjectsCache streamcache.Cache
}

// NewServer creates a new instance of a gRPC namespace server
func NewServer(deps *service.Dependencies) gitalypb.HookServiceServer {
	srv := &server{
		logger:           deps.GetLogger(),
		manager:          deps.GetHookManager(),
		gitCmdFactory:    deps.GetGitCmdFactory(),
		packObjectsCache: deps.GetPackObjectsCache(),
	}

	return srv
}
