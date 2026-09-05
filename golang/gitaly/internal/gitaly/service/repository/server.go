package repository

import (
	"strconv"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
	"gitskiff.dev/gitaly/v15/internal/backup"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/housekeeping"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
	"gitskiff.dev/gitaly/v15/internal/gitaly/service"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/gitaly/transaction"
	"gitskiff.dev/gitaly/v15/internal/grpc/client"
	"gitskiff.dev/gitaly/v15/internal/log"
	"gitskiff.dev/gitaly/v15/internal/streamcache"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

var (
	archiveCacheEnabled = promauto.NewGaugeVec(
		prometheus.GaugeOpts{
			Name: "gitaly_archive_cache_enabled",
			Help: "If set to 1, indicates that the cache for GetArchive has been enabled in this process",
		},
		[]string{"dir", "max_age"},
	)
)

type server struct {
	gitalypb.UnimplementedRepositoryServiceServer
	logger              log.Logger
	conns               *client.Pool
	locator             storage.Locator
	txManager           transaction.Manager
	gitCmdFactory       gitcmd.CommandFactory
	cfg                 config.Cfg
	binDir              string
	loggingCfg          config.Logging
	catfileCache        catfile.Cache
	housekeepingManager housekeeping.Manager
	backupSink          backup.Sink
	backupLocator       backup.Locator
	archiveCache        streamcache.Cache
}

// NewServer creates a new instance of a gRPC repo server
func NewServer(deps *service.Dependencies) gitalypb.RepositoryServiceServer {
	cfg := deps.GetCfg()
	srv := &server{
		logger:              deps.GetLogger(),
		locator:             deps.GetLocator(),
		txManager:           deps.GetTxManager(),
		gitCmdFactory:       deps.GetGitCmdFactory(),
		conns:               deps.GetConnsPool(),
		cfg:                 cfg,
		binDir:              cfg.BinDir,
		loggingCfg:          cfg.Logging,
		catfileCache:        deps.GetCatfileCache(),
		housekeepingManager: deps.GetHousekeepingManager(),
		backupSink:          deps.GetBackupSink(),
		backupLocator:       deps.GetBackupLocator(),
		archiveCache:        streamcache.New(cfg.ArchiveCache, deps.Logger),
	}

	if ac := cfg.ArchiveCache; ac.Enabled {
		maxAge := ac.MaxAge.Duration()
		archiveCacheEnabled.WithLabelValues(
			ac.Dir,
			strconv.Itoa(int(maxAge.Seconds())),
		).Set(1)
	}

	return srv
}

func (s *server) localrepo(repo storage.Repository) *localrepo.Repo {
	return localrepo.New(s.logger, s.locator, s.gitCmdFactory, s.catfileCache, repo)
}
