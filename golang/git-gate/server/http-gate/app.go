package main

import (
	"gitgate/internal/auth"
	"github.com/gorilla/mux"
	"github.com/redis/go-redis/v9"
	"gitskiff.dev/gitaly/v15/client"
)

const statusURLPath = "/http-gate/status"

// App owns the router, the gitaly connection pool and the optional
// Redis auth cache.
type App struct {
	router    *mux.Router
	grpcPool  *client.Pool
	authCache auth.RedisClient
}

// createAuthCache builds the Redis client selected by the auth_cache
// config; unknown modes disable caching entirely.
func (app *App) createAuthCache() {
	switch config.AuthCache.Mode {
	case ModeNormal:
		app.authCache = redis.NewClient(&redis.Options{
			Addr:     config.AuthCache.Address,
			Password: config.AuthCache.Password,
			DB:       config.AuthCache.DB,
			PoolSize: config.AuthCache.PoolSize,
		})

	case ModeSentinel:
		app.authCache = redis.NewFailoverClient(&redis.FailoverOptions{
			MasterName:    config.AuthCache.MasterName,
			SentinelAddrs: config.AuthCache.Addresses,
			Password:      config.AuthCache.Password,
			DB:            config.AuthCache.DB,
			PoolSize:      config.AuthCache.PoolSize,
		})

	case ModeCluster:
		app.authCache = redis.NewClusterClient(&redis.ClusterOptions{
			ClientName: config.AuthCache.ClientName,
			Addrs:      config.AuthCache.Addresses,
			Password:   config.AuthCache.Password,
			PoolSize:   config.AuthCache.PoolSize,
		})

	default:
		app.authCache = auth.NewNullRedisClient()
	}
}

// NewApp builds the router and registers all routes.
func NewApp() (*App, error) {
	app := &App{
		grpcPool: client.NewPool(),
	}
	app.createAuthCache()

	r := mux.NewRouter()
	r.Use(app.Middleware)

	// Git clone / fetch / push
	r.HandleFunc("/{pwn:.+/.+}/info/refs", app.handleInfoRefs).Methods("GET")
	r.HandleFunc("/{pwn:.+/.+}/git-upload-pack", app.handleUploadPack).Methods("POST")
	r.HandleFunc("/{pwn:.+/.+}/git-receive-pack", app.handleReceivePack).Methods("POST")

	// Archive download
	r.UseEncodedPath()
	r.HandleFunc("/{pwn:.+/.+}/repository/archive/{revision_with_format}", app.handleArchiveDownload).Methods("GET")

	// Git LFS Batch API, proxied to lfsd
	r.HandleFunc("/{pwn:.+/.+}/info/lfs/objects/batch", app.handleLFSBatch).Methods("POST")
	r.HandleFunc("/{pwn:.+/.+}/info/lfs/objects/verify", app.handleLFSVerify).Methods("POST")
	r.HandleFunc("/{pwn:.+/.+}/info/lfs/objects/{oid:[0-9a-f]{64}}", app.handleLFSObject).Methods("GET", "PUT")

	// Health check
	r.HandleFunc(statusURLPath, app.handleStatus).Methods("GET")

	// Raw file download
	//   NOTE: When the request type is HEAD, the response body will be nil
	r.HandleFunc("/{pwn:.+/.+}/raw/{ref_with_path:.+}", app.handleRaw).Methods("GET", "HEAD")

	app.router = r
	return app, nil
}
