package auth

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"time"

	"github.com/redis/go-redis/v9"
)

var errForNullRedis = errors.New("redis cache is disabled")

// RedisClient is the subset of the go-redis API used for the auth
// result cache (read-only).
type RedisClient interface {
	Ping(ctx context.Context) *redis.StatusCmd
	Get(ctx context.Context, key string) *redis.StringCmd
	HGet(ctx context.Context, key, field string) *redis.StringCmd
}

// NullRedisClient is a no-op RedisClient: every lookup fails, so
// AuthWithCache always falls back to the auth server.
type NullRedisClient struct {
}

// NewNullRedisClient creates a NullRedisClient.
func NewNullRedisClient() *NullRedisClient {
	return &NullRedisClient{}
}

// Ping implements RedisClient.
func (c *NullRedisClient) Ping(ctx context.Context) *redis.StatusCmd {
	return redis.NewStatusCmd(ctx, "ping")
}

// Get implements RedisClient; it always returns errForNullRedis.
func (c *NullRedisClient) Get(ctx context.Context, key string) *redis.StringCmd {
	result := redis.NewStringCmd(ctx, "get", key)
	result.SetErr(errForNullRedis)
	return result
}

// HGet implements RedisClient; it always returns errForNullRedis.
func (c *NullRedisClient) HGet(ctx context.Context, key, field string) *redis.StringCmd {
	result := redis.NewStringCmd(ctx, "hget", key)
	result.SetErr(errForNullRedis)
	return result
}

var (
	requestTimeout = 6 * time.Second
	dialTimeout    = 1 * time.Second
	keepAlive      = 3 * time.Second

	dialer = &net.Dialer{
		Timeout:   dialTimeout,
		KeepAlive: keepAlive,
	}

	httpTransport = http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		DialContext:           dialer.DialContext,
		ForceAttemptHTTP2:     true,
		MaxIdleConns:          100,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ExpectContinueTimeout: 1 * time.Second,
	}

	httpClient = http.Client{
		Timeout:   requestTimeout,
		Transport: &httpTransport,
	}
)

// newRequest builds a JSON request to the auth server with the given
// user agent.
func newRequest(method, url, ua string, body io.Reader) (*http.Request, error) {
	req, err := http.NewRequest(method, url, body)
	if err != nil {
		return nil, err
	}
	req.Header.Add("Content-Type", "application/json")
	req.Header.Set("User-Agent", ua)
	return req, nil
}
