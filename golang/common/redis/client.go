package redis

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/redis/go-redis/v9"
)

// Client is the subset of the go-redis v9 API this package exposes.
// Callers needing the full API can type-assert the concrete client
// returned by NewClient (it is always one of *redis.Client,
// *redis.FailoverClient or *redis.ClusterClient).
type Client interface {
	Ping(ctx context.Context) *redis.StatusCmd
	Get(ctx context.Context, key string) *redis.StringCmd
	Set(ctx context.Context, key string, value any, expiration time.Duration) *redis.StatusCmd
	SetNX(ctx context.Context, key string, value any, expiration time.Duration) *redis.BoolCmd
	HGet(ctx context.Context, key, field string) *redis.StringCmd
}

// NewClient builds a go-redis v9 client from cfg, selecting the concrete
// client type (Client/FailoverClient/ClusterClient) based on cfg.Mode.
func NewClient(cfg Config) (Client, error) {
	switch cfg.Mode {
	case ModeNormal, "":
		if cfg.Address == "" {
			return nil, errors.New("redis: Address is required in normal mode")
		}
		return redis.NewClient(&redis.Options{
			Addr:     cfg.Address,
			Password: cfg.Password,
			DB:       cfg.DB,
			PoolSize: cfg.PoolSize,
		}), nil
	case ModeSentinel:
		if len(cfg.Addresses) == 0 || cfg.MasterName == "" {
			return nil, errors.New("redis: Addresses and MasterName are required in sentinel mode")
		}
		return redis.NewFailoverClient(&redis.FailoverOptions{
			MasterName:    cfg.MasterName,
			SentinelAddrs: cfg.Addresses,
			Password:      cfg.Password,
			DB:            cfg.DB,
			PoolSize:      cfg.PoolSize,
		}), nil
	case ModeCluster:
		if len(cfg.Addresses) == 0 {
			return nil, errors.New("redis: Addresses is required in cluster mode")
		}
		return redis.NewClusterClient(&redis.ClusterOptions{
			ClientName: cfg.ClientName,
			Addrs:      cfg.Addresses,
			Password:   cfg.Password,
			PoolSize:   cfg.PoolSize,
		}), nil
	default:
		return nil, fmt.Errorf("redis: unsupported mode %q", cfg.Mode)
	}
}
