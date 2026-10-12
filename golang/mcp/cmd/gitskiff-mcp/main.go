// Command gitskiff-mcp is the Gitskiff MCP server: an OAuth resource server
// that exposes the Rails /api/v2 API as MCP tools over Streamable HTTP.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	commonredis "gitskiff.dev/common/redis"

	"gitskiff.dev/mcp/internal/config"
	"gitskiff.dev/mcp/internal/gitskiff"
	"gitskiff.dev/mcp/internal/oauth"
	"gitskiff.dev/mcp/internal/server"
	"gitskiff.dev/mcp/internal/tools"
)

// Set via ldflags, see Makefile.
var (
	VERSION     = "dev"
	BUILDTIME   = ""
	BUILDCOMMIT = ""
	GOVERSION   = ""
)

const shutdownTimeout = 15 * time.Second

func main() {
	configPath := flag.String("c", "config/mcp.yml", "path to the YAML config file")
	showVersion := flag.Bool("v", false, "print version information and exit")
	flag.Parse()

	if *showVersion {
		fmt.Printf("gitskiff-mcp %s (commit %s, built %s, %s)\n", VERSION, BUILDCOMMIT, BUILDTIME, GOVERSION)
		return
	}
	if err := run(*configPath); err != nil {
		fmt.Fprintln(os.Stderr, "gitskiff-mcp:", err)
		os.Exit(1)
	}
}

func run(configPath string) error {
	cfg, err := config.Load(configPath)
	if err != nil {
		return err
	}
	logger, err := newLogger(cfg.Log)
	if err != nil {
		return err
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	var cache commonredis.Client
	if cfg.CacheEnabled() {
		if cache, err = commonredis.NewClient(cfg.RedisConfig()); err != nil {
			return fmt.Errorf("build redis client: %w", err)
		}
		// Not fatal: the verifier falls back to introspecting every request
		if err := cache.Ping(ctx).Err(); err != nil {
			logger.Warn("redis is unreachable, introspection results will not be cached", "error", err)
		}
	}

	httpClient := &http.Client{Timeout: config.Seconds(cfg.App.RequestTimeout)}
	verifier := oauth.NewVerifier(oauth.Options{
		RailsURL:         cfg.App.RailsURL,
		InternalToken:    cfg.App.InternalToken,
		Resource:         cfg.App.PublicURL,
		HTTPClient:       httpClient,
		Cache:            cache,
		CacheTTL:         config.Seconds(cfg.Introspection.CacheTTL),
		InactiveCacheTTL: config.Seconds(cfg.Introspection.InactiveCacheTTL),
		Logger:           logger,
	})
	handler, err := server.New(server.Options{
		Name:                       "gitskiff-mcp",
		Version:                    VERSION,
		PublicURL:                  cfg.App.PublicURL,
		AuthorizationServer:        cfg.App.AuthorizationServer,
		Verifier:                   verifier.Verify,
		Tools:                      &tools.Deps{Client: gitskiff.New(cfg.App.RailsURL, cfg.App.InternalToken, httpClient), MaxResultBytes: cfg.App.MaxResultBytes},
		SessionTimeout:             config.Seconds(cfg.App.SessionTimeout),
		DisableLocalhostProtection: cfg.App.DisableLocalhostProtection,
		Logger:                     logger,
	})
	if err != nil {
		return err
	}

	// No WriteTimeout: SSE streams stay open for the life of a session
	srv := &http.Server{
		Addr:              cfg.App.Address,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	errCh := make(chan error, 1)
	go func() {
		logger.Info("gitskiff-mcp listening", "address", cfg.App.Address, "public_url", cfg.App.PublicURL, "version", VERSION)
		errCh <- srv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		if !errors.Is(err, http.ErrServerClosed) {
			return err
		}
		return nil
	case <-ctx.Done():
	}

	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		// Open SSE streams do not end on their own; close them
		_ = srv.Close()
	}
	return nil
}

func newLogger(cfg config.LogVars) (*slog.Logger, error) {
	var level slog.Level
	if err := level.UnmarshalText([]byte(strings.ToUpper(cfg.Level))); err != nil {
		return nil, fmt.Errorf("log.level: %w", err)
	}
	opts := &slog.HandlerOptions{Level: level}
	if cfg.Format == "json" {
		return slog.New(slog.NewJSONHandler(os.Stdout, opts)), nil
	}
	return slog.New(slog.NewTextHandler(os.Stdout, opts)), nil
}
