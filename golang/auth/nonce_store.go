package auth

import (
	"context"
	"time"

	commonredis "gitskiff.dev/common/redis"
)

// NonceStore claims a nonce exactly once within a TTL window. Claim
// reports true if this is the first time the nonce has been seen.
type NonceStore interface {
	Claim(ctx context.Context, nonce string, ttl time.Duration) (bool, error)
}

// RedisNonceStore adapts a common/redis.Client into a NonceStore using
// SETNX, so the first caller to present a nonce claims it and any later
// request with the same nonce is refused.
type RedisNonceStore struct {
	client commonredis.Client
	prefix string
}

// NewRedisNonceStore builds a RedisNonceStore. prefix is prepended to
// every nonce to namespace the keyspace (e.g. "internal_api_nonce:").
func NewRedisNonceStore(client commonredis.Client, prefix string) *RedisNonceStore {
	return &RedisNonceStore{client: client, prefix: prefix}
}

func (s *RedisNonceStore) Claim(ctx context.Context, nonce string, ttl time.Duration) (bool, error) {
	return s.client.SetNX(ctx, s.prefix+nonce, 1, ttl).Result()
}
