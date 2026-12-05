package main

import (
	"context"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/cockroachdb/errors"
	"github.com/flamego/flamego"
	"github.com/sourcegraph/conc"

	commonredis "gitskiff.dev/common/redis"
	internalauth "gitskiff.dev/internalauth"
	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/janitor"
	"gitskiff.dev/lfsd/internal/logx"
	"gitskiff.dev/lfsd/internal/storage"
	"gitskiff.dev/lfsd/internal/strx"
)

// Set via ldflags.
var (
	buildDate   string
	buildCommit string
)

func main() {
	configPath := strx.Coalesce(os.Getenv("LFSD_CONFIG_PATH"), "config.ini")
	config, err := loadConfig(configPath)
	if err != nil {
		// Logger is not yet available, write to stderr and exit.
		_, _ = os.Stderr.WriteString("Failed to load config: " + err.Error() + "\n")
		os.Exit(1)
	}

	ctx := context.Background()
	logger := setupLogging(config.Log)

	logger.InfoContext(ctx, "Storage initialized", "type", config.Storage.Type(), "scheme", config.Storage.Scheme())

	db, err := database.New(ctx, logger.Scoped("database"), config.Database)
	if err != nil {
		logger.FatalContext(ctx, "Failed to connect to database", "error", err)
	}

	redisClient, err := commonredis.NewClient(config.Redis)
	if err != nil {
		logger.FatalContext(ctx, "Failed to build Redis client", "error", err)
	}
	nonceStore := internalauth.NewRedisNonceStore(redisClient, "internal_api_nonce:")

	f := flamego.New()
	f.Map(logger)
	f.Use(flamego.Recovery())

	f.Get("/healthz", serveHealthz(db))

	// Everything else is reachable only through a component holding the
	// internal token: Rails (/admin), ssh-gate (/internal/transfer) and
	// http-gate (the LFS Batch API).
	signed := requireInternalSignature(config.Auth.InternalToken, nonceStore)
	signedNoBody := requireInternalSignatureNoBody(config.Auth.InternalToken, nonceStore)

	// Admin endpoints called by the gitskiff Rails app (repo settings pages).
	f.Group("/admin/repos/{owner}/{repo}", func() {
		f.Get("/objects", serveAdminRepoObjects(db))
		f.Get("/objects/{oid}", serveAdminDownload(db, config.Storage))
	}, signed)

	// git-lfs-transfer sessions bridged by ssh-gate for SSH remotes.
	f.Get("/internal/transfer/{owner}/{repo}",
		signed,
		serveTransfer(db, config.Storage, config.Server.MaxObjectSize),
	)

	// LFS Batch API, proxied by http-gate after it authorized the client
	// against Rails. Object bodies are streamed, so their signature leaves
	// the body out (integrity comes from the oid and size).
	f.Group("/{owner}/{repo}/info/lfs/objects", func() {
		f.Post("/batch", signed, serveBatch(db, config.Server.ExternalURL, config.Server.MaxObjectSize))
		f.Get("/{oid}", signedNoBody, serveDownload(db, config.Storage))
		f.Put("/{oid}", signedNoBody, serveUpload(db, config.Storage, config.Server.MaxObjectSize))
		f.Post("/verify", signed, serveVerify(db, config.Storage))
	})

	ctx, stop := signal.NotifyContext(ctx, syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	srv := &http.Server{
		Addr:    config.Server.ListenAddress,
		Handler: f,
	}

	var routines conc.WaitGroup
	routines.Go(func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.ErrorContext(ctx, "HTTP server exited unexpectedly", "error", err)
		}
		stop()
	})
	routines.Go(func() {
		<-ctx.Done()
		logger.WarnContext(ctx, "Server shutdown requested")
		if err := srv.Shutdown(context.Background()); err != nil {
			logger.ErrorContext(ctx, "Failed to shut down HTTP server gracefully", "error", err)
		}
	})
	routines.Go(func() {
		janitor.New(db, config.Storage).Run(ctx, logger.Scoped("janitor"))
	})
	routines.Go(func() {
		checkStorage(ctx, logger.Scoped("storage"), config.Storage)
	})

	logger.InfoContext(ctx, "Server ready",
		"buildDate", buildDate, "buildCommit", buildCommit,
		"listenAddr", config.Server.ListenAddress,
	)
	if r := routines.WaitAndRecover(); r != nil {
		logger.FatalContext(ctx, "Server panicked", "panic", r.Value, "stack", string(r.Stack))
	}
}

const (
	// storageCheckAttempts is how often the bucket is asked for before a
	// store that never answered is given up on (the SDK retries a failing
	// call itself, on top of this).
	storageCheckAttempts = 3
	// storageCheckBackoff doubles with every attempt: 1s, 2s.
	storageCheckBackoff = time.Second
)

// checkStorage confirms once at boot that object storage holds the bucket the
// backend is configured for: a presigning backend is only as good as that
// bucket, and nobody creates it on lfsd's behalf — it may be any
// S3-compatible service, provisioned by the operator. The answer goes to the
// log and the server keeps running: object storage may still be starting (it
// does under Procfile.dev, where everything boots at once), and a store that
// is down must not take the rest down with it. An unreachable store is asked
// again a few times; a missing bucket is a final answer.
func checkStorage(ctx context.Context, logger *logx.Logger, backend storage.Backend) {
	checker, ok := backend.(storage.BucketChecker)
	if !ok {
		return
	}
	for attempt := 1; ; attempt++ {
		err := checker.CheckBucket(ctx)
		switch {
		case err == nil:
			logger.InfoContext(ctx, "Storage bucket ready")
			return
		case errors.Is(err, storage.ErrBucketNotFound), attempt == storageCheckAttempts:
			logger.ErrorContext(ctx, "Storage bucket check failed", "error", err)
			return
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(storageCheckBackoff << (attempt - 1)):
		}
	}
}

// repoNameFromContext builds the canonical "owner/name" repo path, stripping
// the optional ".git" suffix git clients send.
func repoNameFromContext(c flamego.Context) string {
	repo := strings.TrimSuffix(c.Param("repo"), ".git")
	return strings.ToLower(c.Param("owner") + "/" + repo)
}

func serveHealthz(db *database.DB) flamego.Handler {
	return func(c flamego.Context, logger *logx.Logger) {
		if err := db.Ping(c.Request().Context()); err != nil {
			logger.ErrorContext(c.Request().Context(), "Health check failed", "error", err)
			http.Error(c.ResponseWriter(), http.StatusText(http.StatusServiceUnavailable), http.StatusServiceUnavailable)
			return
		}
		c.ResponseWriter().WriteHeader(http.StatusOK)
		_, _ = c.ResponseWriter().Write([]byte("ok"))
	}
}
